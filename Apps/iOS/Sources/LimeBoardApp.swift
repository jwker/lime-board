import LimeBoardCore
import OSLog
import LimeBoardSharedUI
import SwiftUI

@main
struct LimeBoardApp: App {
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate

    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

/// 根视图：只有两种界面。账号不一致时整屏只有拦截页，旧账号的数据连库都没打开。
private struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if case .accountMismatch(let mismatch) = model.state {
                AccountGateView(
                    mismatch: mismatch,
                    errorText: model.accountMismatchError,
                    isWorking: model.isAdoptingAccount
                ) {
                    Task { await model.adoptCurrentAccount() }
                }
            } else {
                HomeView()
            }
        }
        .noticeAlert(model.notices)
    }
}

/// 本机数据属于另一个 iCloud 账号时，拦截页要显示的东西。
///
/// 只放显示用的 ID 与数量，不放仓库、不放记录：这一页出现时旧账号的数据连库都没打开。
struct AccountMismatch: Equatable, Sendable {
    /// 这台设备上那份数据所属账号的用户记录 ID。
    var localUserRecordID: String
    /// 当前登录账号的用户记录 ID。
    var currentUserRecordID: String
    /// 本机还有多少项改动没上传过。换账号会丢掉这些，要先说清楚。
    var pendingUploadCount: Int

    /// CloudKit 只给用户记录 ID，不给邮箱。取前八位够认出是哪个账号。
    var localAccountText: String { "用户 \(localUserRecordID.prefix(8))" }
    var currentAccountText: String { "用户 \(currentUserRecordID.prefix(8))" }
}

/// 应用级状态：只负责建立仓储，其余状态由各界面自己持有。
@MainActor
@Observable
final class AppModel {
    enum State {
        case loading
        case ready(SwiftDataBoardRepository)
        case failed(String)
        /// 本机数据属于另一个 iCloud 账号。库里一条记录都没读，界面只有拦截页，
        /// 用户确认换到当前账号的数据之后才继续。
        case accountMismatch(AccountMismatch)
    }

    private(set) var state: State = .loading
    /// 每次准备完成加一，界面靠它重读数据。
    private(set) var dataGeneration = 0
    let profile: SyncProfile
    /// 以 `.none` 打开同一个数据库，不连 CloudKit。降级阶梯的验证入口，仅 Debug 可由启动参数打开。
    let syncDisabled: Bool
    /// 同步开关的取值。设置页显示的是它：改动立即保存，下次启动按它打开数据库。
    private(set) var syncEnabledPreference: Bool
    /// 当前这次运行有没有连 CloudKit。开关改了但还没重启时，它和开关不一致。
    private(set) var isSyncEnabled: Bool
    /// 登录账号在这个容器里的用户记录 ID，设置页显示账号用。
    private(set) var accountUserRecordID: String?
    let imageStore: ImageStore?
    private(set) var diagnostics: SyncDiagnostics?
    /// 外部变化的信号：其他设备SYNC进来时，计数加一，界面据此重读。
    private(set) var activity: SyncActivity?
    /// SYNC状态：事件通知、账号状态与本机写入共同决定。
    private(set) var statusMonitor: SyncStatusMonitor?
    private(set) var accountNotice: String?
    /// 图片同步：原图传到云端，本机缺图时取回来。
    private(set) var mediaQueue: MediaUploadQueue?
    /// 图片同步的状态：还有多少张没传上去、上次为什么失败。诊断页显示它。
    var mediaStatusText: String {
        guard let queue = mediaQueue else { return "" }
        var parts: [String] = []
        if queue.pendingCount > 0 {
            parts.append("\(queue.pendingCount) 张待上传")
        }
        if let failure = queue.lastFailure {
            parts.append(failure)
        }
        return parts.joined(separator: " · ")
    }
    /// 图片同步的失败提示（配额不足等）。界面弹一次就清掉。
    private(set) var mediaNotice: String?
    let images: MediaImages
    /// 应用级失败提示。界面写失败时报到最近的弹窗，不再静默。
    let notices = NoticeCenter()
    /// 本机备份仓库。创建失败时为 nil，界面显示原因。
    private(set) var backupStore: LocalBackupStore?
    /// 账号匹配的完整备份，按时间倒序。
    private(set) var localBackups: [LocalBackupInfo] = []
    /// 最近一次创建备份失败的原因。
    private(set) var backupFailureText: String?
    /// 已暂存但还没执行的恢复请求。
    private(set) var restoreStaged: LocalRestoreRequest?
    /// 最近一次启动执行恢复的结果提示。
    private(set) var restoreNotice: String?

    init() {
        let profile = Self.resolveProfile()
        let syncDisabled = Self.resolveSyncDisabled()
        self.profile = profile
        self.syncDisabled = syncDisabled
        // `local` 配置不连 CloudKit，开关对它没有意义，固定为关。
        let preference = profile.containerIdentifier == nil ? false : SyncPreference.isEnabled
        self.syncEnabledPreference = preference
        self.isSyncEnabled = preference
        Self.logStartup(profile: profile, syncDisabled: syncDisabled)
        let store = (try? ImageStore.root(for: profile)).map(ImageStore.init(root:))
        imageStore = store
        images = MediaImages(store: store)
        do {
            backupStore = try LocalBackupStore()
        } catch {
            backupStore = nil
            backupFailureText = "无法打开本机备份目录：\(error.localizedDescription)"
        }
        localBackupsState.onRefresh = { [weak self] in
            Task { await self?.refreshLocalBackups() }
        }
        localBackupsState.onRestore = { [weak self] backup in
            guard let self else { return "应用已经退出。" }
            return await self.stageRestore(backup)
        }
        syncLocalBackupsState()
        Task { await prepare() }
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
    }

    /// 界面订阅这个值。没有信号源时恒为 0，界面不会因此重读。
    var generation: Int { activity?.generation ?? 0 }

    /// 设置页与诊断页显示的一句话。
    var syncStatusText: String { statusMonitor?.status.displayText ?? "—" }
    var syncStatusSource: String { statusMonitor?.source ?? "—" }

    /// 设置页显示的账号。CloudKit 不给 Apple ID 的邮箱，只给容器里的用户记录 ID。
    var accountText: String {
        AccountIdentity.text(status: accountStatus, userRecordID: accountUserRecordID)
    }

    /// 当前账号状态。设置页与诊断页都用它。
    private(set) var accountStatus: CloudAccountStatus = .undetermined

    /// 待上传账本：本机改了什么、还没被成功导出，逐条记在这里。
    private(set) var ledger: PendingUploadLedger?
    /// 待上传清单，按修改时间倒序。
    private(set) var pendingUploads: [PendingUploadItem] = []
    /// 「立即同步」这一次的结果。
    private(set) var syncAttempt: SyncAttempt = .idle
    /// 账本里还有待上传的对象，本机库却是空的：数据被清掉过。
    private(set) var missedDataNotice: String?
    /// 拦截页上「没切成」的一句话。清不掉本机数据时显示它，并且不打开库。
    private(set) var accountMismatchError: String?
    /// 正在执行「换成当前账号」：删本机那份 → 重新开库。拦截页的按钮据此置灰。
    private(set) var isAdoptingAccount = false
    #if DEBUG
    /// 拦截页是 `-fakeAccountMismatch` 造出来的。这种情况下不写账号归属文件：
    /// 写进去的是一串假的用户记录 ID，下次启动会把真实账号也当成不一致。
    private var isSimulatedAccountMismatch = false
    #endif

    /// 待上传数量，设置页与诊断页一行。
    var pendingUploadCount: Int { ledger?.count ?? 0 }

    /// 界面显示的待上传提示。
    var pendingUploadText: String {
        pendingUploadCount == 0 ? "没有待上传的改动" : "待上传 \(pendingUploadCount) 项"
    }

    /// 上次失败的一句话，带时间。成功之后自动消失。
    var lastFailureText: String? {
        guard let failure = statusMonitor?.lastFailure, let reason = failure.failureReason else { return nil }
        return "\(reason)（\(SyncRelativeTime.text(for: failure.endedAt))）"
    }

    var lastSyncedText: String {
        guard let date = statusMonitor?.lastSyncedAt else { return "还没有成功SYNC过" }
        return SyncRelativeTime.text(for: date)
    }

    /// 能不能开关同步。`local` 配置不连 CloudKit，没有开关。
    var canToggleSync: Bool { profile.containerIdentifier != nil }

    /// 这次运行打开的库是不是真的连着 CloudKit。开关开着但按 `.none` 打开（确认不了账号）
    /// 时为 `false`，界面据此不说「同步到 iCloud 已开」。
    private(set) var syncIsActiveThisRun = false

    var isLoading: Bool {
        if case .loading = state { return true }
        return false
    }

    /// 常驻同步告警：上次失败或待上传改动太旧。纯判断在 Core 里。
    var syncWarningText: String? {
        SyncWarningLogic.warningText(
            lastFailureReason: statusMonitor?.lastFailure?.failureReason,
            pendingEntries: ledger?.entries ?? [],
            syncActive: syncIsActiveThisRun,
            now: .now
        )
    }

    /// 设置页里「本机备份」一节的入口状态。引用类型，界面打开后共享同一份。
    let localBackupsState = LocalBackupsState()

    /// 把当前备份状态写进入口对象，推入后的备份列表同步刷新。
    private func syncLocalBackupsState() {
        if let first = localBackups.first {
            localBackupsState.latestText = "\(Self.backupTimeFormatter.string(from: first.createdAt))（\(first.kind.displayText)）"
        } else {
            localBackupsState.latestText = "还没有可用备份"
        }
        localBackupsState.backups = localBackups
        localBackupsState.failureText = backupFailureText
        localBackupsState.accountText = accountUserRecordID.map { "用户 \($0.prefix(8))" } ?? ""
        localBackupsState.restoreStagedText = restoreStaged == nil ? nil : "已暂存恢复请求，退出并重新打开应用后生效。"
    }

    /// 刷新本机备份列表与暂存状态。
    func refreshLocalBackups() async {
        guard let backupStore else {
            localBackups = []
            restoreStaged = nil
            syncLocalBackupsState()
            return
        }
        localBackups = await backupStore.backups(for: profile, matchingAccount: accountUserRecordID)
        restoreStaged = await backupStore.pendingRestoreRequest(for: profile)
        syncLocalBackupsState()
        if let diagnostics {
            var updated = diagnostics
            updated.latestCompleteBackupAt = localBackups.first?.createdAt
            updated.latestCompleteBackupKind = localBackups.first?.kind
            updated.backupFailureText = backupFailureText
            self.diagnostics = updated
        }
    }

    /// 暂存恢复请求。真正的替换在下次启动、查账号与开库之前执行。
    /// 暂存恢复请求。成功返回 nil，失败返回给界面弹窗的说明。
    /// 结果在备份列表页自己的弹窗里显示，不走根视图的提示中心——根视图弹窗会把设置页带走。
    func stageRestore(_ backup: LocalBackupInfo) async -> String? {
        guard let backupStore else {
            return "本机备份目录打不开，没法恢复。"
        }
        if profile.containerIdentifier != nil, backup.accountUserRecordID != accountUserRecordID {
            return "这份备份属于另一个 iCloud 账号，当前账号下不能恢复。"
        }
        do {
            try await backupStore.stageRestore(backupID: backup.id, for: profile)
            restoreStaged = await backupStore.pendingRestoreRequest(for: profile)
            syncLocalBackupsState()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - 启动

    /// 先查账号归属，再决定拿哪份数据开场。
    ///
    /// 三种结果：
    /// - 归属一致，或者这台设备第一次记归属：带 CloudKit 打开同一个库。
    /// - 归属不一致：本机这份属于旧账号。**库不开、内容不显示、不导出**，只给一页拦截，
    ///   用户确认之后才清掉本机这份、换成当前账号的库（`adoptCurrentAccount()`）。
    /// - 确认不了当前是哪个账号：按 `.none` 打开同一个库，页面顶部提醒，什么都不删。
    ///   这种情况拦不得：用户没法同意一个问不出来的账号，拦下来等于应用打不开。
    private func prepare() async {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetStore") {
            try? ModelContainerFactory.eraseStore(for: profile)
            // 库清掉了，账本留着只会在下次启动时误报「数据可能被清掉过」。
            if let url = PendingUploadLedger.url(for: profile) {
                try? FileManager.default.removeItem(at: url)
            }
            // 待执行的恢复请求与进度日志也一起清掉，避免两个破坏性操作叠加。
            if let backupStore {
                await backupStore.clearPendingRestoreState(for: profile)
            }
        }
        #endif

        // 恢复必须在查询当前 CloudKit 账号与打开容器之前执行。恢复出的归属文件
        // 随后照常走归属检查：旧账号快照会导向拦截页，不会把内容显示给新账号。
        if let backupStore {
            let ownershipBeforeRestore = AccountOwnershipStore.read(for: profile)
            let outcome = await backupStore.applyPendingRestore(
                for: profile,
                currentOwnership: ownershipBeforeRestore
            )
            switch outcome {
            case .none:
                break
            case .restored:
                restoreNotice = "已按暂存的请求恢复本机备份。"
                notices.report("已恢复本机备份；如果它属于另一个 iCloud 账号，会停在账号拦截页。", title: "备份已恢复")
            case .failed(let message, let dataTouched):
                restoreNotice = message
                if dataTouched {
                    // 替换已经开始过：不打开半新半旧的数据，留着日志让下次启动重试。
                    state = .failed("恢复本机备份没有完成：\(message)。当前数据可能不完整，请重启应用重试恢复。")
                    restoreStaged = await backupStore.pendingRestoreRequest(for: profile)
                    return
                } else {
                    notices.report(message, title: "恢复没有执行")
                }
            }
        }

        #if DEBUG
        if args.contains("-fakeAccountMismatch") {
            // 界面测试用：模拟器里没有 iCloud 账号，真实的账号不一致造不出来。
            // 伪造一条不一致，走完整的拦截页与「切换到当前账号的数据」流程。
            isSimulatedAccountMismatch = true
            accountStatus = .available
            state = .accountMismatch(
                AccountMismatch(
                    localUserRecordID: "AAAA0000-OLD-ACCOUNT-0000-000000000000",
                    currentUserRecordID: "BBBB1111-NEW-ACCOUNT-1111-111111111111",
                    pendingUploadCount: 2
                )
            )
            return
        }
        #endif

        var disableSync = syncDisabled || !isSyncEnabled
        var status: CloudAccountStatus = profile.containerIdentifier == nil ? .notConfigured : .undetermined
        if disableSync { status = .disabled }
        var notice: String?
        var mismatch: AccountMismatch?

        if let identifier = profile.containerIdentifier, !disableSync {
            let latest = await CloudAccount.status(containerIdentifier: identifier)
            status = latest
            syncLog.notice("账号状态 \(latest.displayText, privacy: .public)")
            let ownershipState = AccountOwnershipStore.read(for: profile)
            if latest == .available,
               let current = await CloudAccount.currentUserRecordID(containerIdentifier: identifier) {
                accountUserRecordID = current
                switch ownershipState {
                case .found(let stored):
                    if stored.userRecordID != current {
                        // 本机这份属于旧账号。一条都不读、不显示、不导出，交给拦截页。
                        mismatch = AccountMismatch(
                            localUserRecordID: stored.userRecordID,
                            currentUserRecordID: current,
                            pendingUploadCount: PendingUploadLedger(
                                url: PendingUploadLedger.url(for: profile)
                            ).count
                        )
                        syncLog.error("账号归属不一致，本次不打开数据库，等用户确认换到当前账号")
                    }
                case .missing:
                    // 这台设备第一次记归属：只有归属文件写入成功后才建立基线。
                    do {
                        try AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
                    } catch {
                        disableSync = true
                        status = .disabled
                        notice = "没能保存这台设备的账号归属记录（\(error.localizedDescription)）。为了不让本机数据进错账号，这次启动不连 iCloud，本机数据都还在。重启应用后再试。"
                        syncLog.error("归属基线写入失败，本次不连 iCloud")
                    }
                case .unreadable:
                    // 文件在但读不出来：不能当成首次启动覆盖，也不能连 CloudKit。
                    disableSync = true
                    status = .disabled
                    notice = "账号归属文件读不出来。为了不覆盖原来的归属记录，也为了不让本机数据进错账号，这次启动不连 iCloud，本机数据都还在。重启应用后再试。"
                    syncLog.error("归属文件损坏读不出，本次不覆盖原文件、不连 iCloud")
                }
            } else if ownershipState != .missing, Self.cannotVerifyAccount(latest) {
                // 有归属记录（或归属文件损坏），但这次确认不了当前登录的是哪个账号：
                // 不拿本机数据去赌。确认不了账号时带 CloudKit 打开，万一换了账号，旧数据就会被写进新账号。
                disableSync = true
                status = .disabled
                notice = "这次没能确认当前的 iCloud 账号（\(latest.displayText)）。为了不让本机数据进错账号，这次启动不连 iCloud，本机数据都还在。重启应用或等 iCloud 恢复后再试。"
                syncLog.error("账号无法确认，本次不连 iCloud 打开")
            }
        }
        accountStatus = status
        if let mismatch {
            state = .accountMismatch(mismatch)
            return
        }
        await openStore(disableSync: disableSync, notice: notice)
    }

    /// 这个账号状态算不算「确认不了当前是哪个账号」。
    ///
    /// 未登录与受限是确定的「没有可用账号」，这时带 CloudKit 打开也写不上去，
    /// 不妨碍使用；只有「可能登着别的账号但问不出来」才要保守处理。
    static func cannotVerifyAccount(_ status: CloudAccountStatus) -> Bool {
        switch status {
        case .available, .undetermined, .temporarilyUnavailable, .failed:
            true
        case .noAccount, .restricted, .notConfigured, .disabled:
            false
        }
    }

    /// 用户在拦截页上确认：这台设备上属于旧账号的那份数据作废，换成当前账号的库。
    ///
    /// 走到这里时还没有任何容器打开这个库，所以删完当场就能带 CloudKit 重新打开，
    /// 不用像以前那样记个标记等下次启动。
    ///
    /// 删不成就绝不开库：带着旧账号的数据去连当前账号，等于把它们推进别人的账号。
    /// 旧账号的数据本来就在它自己的 iCloud 里，删掉本机这份不丢云端那一条。
    func adoptCurrentAccount() async {
        guard case .accountMismatch(let mismatch) = state, !isAdoptingAccount else { return }
        isAdoptingAccount = true
        defer { isAdoptingAccount = false }
        #if DEBUG
        let simulated = isSimulatedAccountMismatch
        #else
        let simulated = false
        #endif
        if simulated {
            // 模拟的不一致只走界面流程：不真清库、不写假归属、不留备份。
            // 用一份内存空库证明「切换后落到当前账号的空库」，真实本机数据保持原样。
            accountUserRecordID = mismatch.currentUserRecordID
            accountMismatchError = nil
            do {
                let container = try ModelContainerFactory.inMemory()
                state = .ready(SwiftDataBoardRepository(container: container))
            } catch {
                accountMismatchError = "模拟切换失败：\(error.localizedDescription)"
                return
            }
            refreshPendingUploads()
            await refreshLocalBackups()
            dataGeneration += 1
            return
        }
        // 删本机旧账号数据之前先留一份完整快照。备份失败就什么都不删。
        if let backupStore {
            do {
                let backup = try await backupStore.createBackup(
                    for: profile,
                    kind: .beforeAccountSwitch,
                    accountUserRecordID: mismatch.localUserRecordID,
                    requireStore: true
                )
                if backup != nil {
                    syncLog.notice("换账号前备份完成")
                }
            } catch {
                backupFailureText = "换账号前备份失败：\(error.localizedDescription)"
                accountMismatchError = "切换前没能备份本机数据：\(error.localizedDescription)。旧数据没有被改动，请稍后再试。"
                syncLog.error("换账号前备份失败，未删除本机数据 \(error.localizedDescription, privacy: .public)")
                return
            }
        } else {
            accountMismatchError = "本机备份目录打不开，不能在没有备份的情况下切换账号。旧数据没有被改动，请重启应用后再试。"
            return
        }
        do {
            try ModelContainerFactory.eraseStore(for: profile)
        } catch {
            accountMismatchError = "没能清掉这台设备上属于旧账号的数据：\(error.localizedDescription)。旧数据没有被改动，请重启应用后再试。"
            syncLog.error("换成当前账号前清本机失败 \(error.localizedDescription, privacy: .public)")
            return
        }
        // 账本记的是旧账号那些改动，对象已经不存在。留着只会在下次启动时误报「数据可能被清掉过」。
        if let url = PendingUploadLedger.url(for: profile) {
            try? FileManager.default.removeItem(at: url)
        }
        var ownershipNotice: String?
        do {
            try AccountOwnershipStore.save(
                AccountOwnership(userRecordID: mismatch.currentUserRecordID),
                for: profile
            )
        } catch {
            // 旧归属文件保留：本次不连 CloudKit，下次启动还会安全拦截。
            ownershipNotice = "新账号的归属记录没能保存（\(error.localizedDescription)）。为安全起见，这次启动不连 iCloud；下次启动还会再核对账号。"
            syncLog.error("换账号后归属写入失败，本次不连 iCloud \(error.localizedDescription, privacy: .public)")
        }
        accountUserRecordID = mismatch.currentUserRecordID
        accountMismatchError = nil
        syncLog.notice("已按用户确认改用当前账号，旧账号数据已先备份再清掉")
        state = .loading
        await openStore(disableSync: ownershipNotice != nil, notice: ownershipNotice)
    }

    func clearMissedDataNotice() {
        missedDataNotice = nil
    }

    /// 打开数据库，装上状态监听与图片同步。
    ///
    /// 每次启动只走一次；「换成当前账号的数据」也是走这里把新库打开。
    private func openStore(disableSync: Bool, notice: String?) async {
        let args = ProcessInfo.processInfo.arguments
        syncIsActiveThisRun = !disableSync && !syncDisabled && profile.containerIdentifier != nil
        let monitor = SyncStatusMonitor(accountStatus: accountStatus, containerIdentifier: profile.containerIdentifier)
        monitor.start(disabled: disableSync || syncDisabled || profile.containerIdentifier == nil)
        #if DEBUG
        if args.contains("-dumpSyncEvents") {
            monitor.onEvent = { syncLog.notice("SYNC事件 \($0, privacy: .public)") }
        }
        #endif
        statusMonitor = monitor

        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: profile))
        self.ledger = ledger
        monitor.notePendingUploads(ledger.count)
        // 导出成功才结账：用事件的起点时间作分界，事件开始之后落盘的改动留到下一次。
        monitor.onEventEnded = { [weak self] outcome in
            guard let self else { return }
            if outcome.phase == .export, outcome.succeeded {
                self.ledger?.prune(uploadedBefore: outcome.startedAt)
            }
            monitor.notePendingUploads(self.ledger?.count ?? 0)
            self.refreshPendingUploads()
        }

        do {
            // 打开之前先留一份完整本机备份：此刻没有容器开着这个文件，复制是干净的。
            // 失败只告警，不挡启动。
            if let backupStore {
                do {
                    if let backup = try await backupStore.createBackup(
                        for: profile,
                        kind: .daily,
                        requireStore: true
                    ) {
                        backupFailureText = nil
                        syncLog.notice("今日本机备份 \(backup.id, privacy: .public)")
                    }
                } catch {
                    backupFailureText = "每日备份失败：\(error.localizedDescription)"
                    syncLog.error("每日本机备份失败 \(error.localizedDescription, privacy: .public)")
                }
            }
            let container = try ModelContainerFactory.persistent(for: profile, disableSync: disableSync)
            let repository = SwiftDataBoardRepository(container: container, onWrite: { [weak self] changes in
                // 不连 CloudKit 的这次运行没有「待上传」可言，不往账本里记。
                guard let self, !disableSync else { return }
                self.ledger?.record(changes)
                monitor.notePendingUploads(self.ledger?.count ?? 0)
                self.refreshPendingUploads()
            })
            #if DEBUG
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? imageStore : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
            #endif
            state = .ready(repository)
            activity = SyncActivity(container: container)
            setupMediaSync(repository: repository, enabled: !disableSync)
            dumpHistoryAuthorsIfRequested()
            refreshPendingUploads()
            detectMissedData(repository: repository)
        } catch {
            syncLog.error("打开数据库失败 \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }

        await refreshLocalBackups()
        diagnostics = makeDiagnostics(accountStatus: accountStatus)
        accountNotice = notice
        if notice != nil {
            // 账号变了，云端那份图片记录属于旧账号，本机名单也要清掉。
            mediaQueue?.resetAfterAccountChange()
        }
        dataGeneration += 1
    }

    /// 待上传清单重算。账本变了或者库变了才调，不放在每次读取时算：每行都要回库查一次名字。
    private func refreshPendingUploads() {
        guard let repository, let ledger else {
            pendingUploads = []
            return
        }
        let entries = ledger.entries.sorted { $0.changedAt > $1.changedAt }
        pendingUploads = entries.prefix(200).map { entry in
            PendingUploadItem(
                id: entry.identity,
                kind: entry.kind,
                title: repository.syncDisplayTitle(for: entry.kind, id: entry.id)
                    ?? (entry.isDeletion ? "已删除" : "已不在本机"),
                changedAt: entry.changedAt,
                isDeletion: entry.isDeletion
            )
        }
    }

    /// 账本里还有待上传的东西，本机库却是空的：数据被清掉过，要让人知道。
    ///
    /// 发现得早还能从备份里找回来；不说的话用户只能看到一片空白。
    private func detectMissedData(repository: SwiftDataBoardRepository) {
        guard pendingUploadCount > 0 else { return }
        let spaces = (try? repository.spaceList().count) ?? 0
        let archived = (try? repository.archivedSpaces().count) ?? 0
        guard spaces + archived == 0 else { return }
        missedDataNotice = "这次启动发现本机库是空的，但账本里还记着 \(pendingUploadCount) 项没上传过的改动。数据可能被清掉过。请到「设置 → 本机备份」查看最近的完整备份，确认后可以恢复。"
        syncLog.error("本机库为空但账本有 \(self.pendingUploadCount) 项待上传")
    }

    /// 回到前台：重算状态并请镜像拉一次远端变化。事件通知丢了时靠它收尾。
    func noteForeground() {
        statusMonitor?.noteForeground()
        SyncRequest.requestRemoteChange()
    }

    /// 切换同步开关。
    ///
    /// 偏好立即保存，但**下次启动才生效**：Core Data 的镜像在一个进程里只允许一个
    /// 容器连同一个库文件，立即生效要重开数据库，而重开时旧的容器往往还被界面
    /// 持有（撤销条、卡片详情、归档列表都拿着仓储），会出现两个容器同时写同一个
    /// 文件，或者新的镜像注册失败。所以这里只存偏好，由下次启动按新值打开库。
    func setSyncEnabled(_ enabled: Bool) {
        guard canToggleSync, enabled != syncEnabledPreference else { return }
        syncEnabledPreference = enabled
        SyncPreference.isEnabled = enabled
        syncLog.notice("同步开关 \(enabled ? "开" : "关", privacy: .public)，下次启动生效")
    }

    /// 开关改了但当前这次运行还没按新值打开数据库。
    var syncChangePendingRestart: Bool { syncEnabledPreference != isSyncEnabled }

    /// 立即同步：拉一次远端变化，并把待传的图片传上去，然后等结果。
    ///
    /// 拉取靠发一个「远端有变化」的通知，请 Core Data 的镜像现在就去拉；推送靠本机
    /// 改动落地时的导出，图片另外补传。
    ///
    /// 按下之后要看得出结果：等下一个事件结束，等不到就说没收到结果，不再按下就没下文。
    func syncNow() async {
        guard !syncAttempt.isRunning else { return }
        syncAttempt = .running(.now)
        SyncRequest.requestRemoteChange()
        await mediaQueue?.scanAndUpload()
        let outcome = await statusMonitor?.nextEventEnd(within: .seconds(20))
        if let outcome {
            if outcome.succeeded {
                syncAttempt = .succeeded(outcome.endedAt)
            } else {
                syncAttempt = .failed(reason: outcome.failureReason ?? "未知原因", date: outcome.endedAt)
            }
        } else {
            syncAttempt = .noResult(.now)
        }
        mediaNotice = mediaQueue?.lastFailure
    }

    /// 图片同步的装配。`local` 配置不连 CloudKit，不建这些东西；同步开关关掉时也不建，
    /// 否则本机的图片会继续往云端传。
    private func setupMediaSync(repository: any BoardRepository, enabled: Bool) {
        guard enabled, let containerIdentifier = profile.containerIdentifier, let store = imageStore else { return }
        let sync = MediaAssetSync(containerIdentifier: containerIdentifier, store: store)
        let queue = MediaUploadQueue(
            assetSync: sync,
            store: store,
            ledger: MediaUploadLedger(url: MediaUploadLedger.url(for: store)),
            repository: repository
        )
        mediaQueue = queue
        images.onMissingImage = { [weak self] name, folder in
            Task { @MainActor in
                guard let self else { return }
                if await sync.fetchIfMissing(name: name, to: folder) {
                    self.images.invalidate()
                }
            }
        }
        Task { @MainActor in
            await queue.scanAndUpload()
            self.mediaNotice = queue.lastFailure
        }
    }

    /// `-dumpHistoryAuthors` 只给 Debug 用：把最近的历史事务作者打出来，确认 CloudKit 导入用哪个标识。
    private func dumpHistoryAuthorsIfRequested() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-dumpHistoryAuthors") else { return }
        Task {
            try? await Task.sleep(for: .seconds(12))
            for author in activity?.recentAuthors() ?? [] {
                syncLog.notice("历史作者 \(author, privacy: .public)")
            }
        }
        #endif
    }

    /// 账号变过时，把旧库以 `.none` 打开并导出全部看板。返回 `nil` 表示备份失败。
    /// 只在用户确认换账号的那次启动里用，且主容器还没打开。


    // MARK: - SYNC诊断与账号归属

    /// 诊断页打开时：只重读账号状态与字段，不重复账号切换的处理。
    func refreshSyncDiagnostics() async {
        await refreshLocalBackups()
        guard !syncDisabled, let identifier = profile.containerIdentifier else {
            diagnostics = makeDiagnostics(accountStatus: syncDisabled ? .disabled : .notConfigured)
            return
        }
        let status = await CloudAccount.status(containerIdentifier: identifier)
        diagnostics = makeDiagnostics(accountStatus: status)
    }

    /// 诊断字段：磁盘事实 + 当前备份健康状态。
    private func makeDiagnostics(accountStatus: CloudAccountStatus) -> SyncDiagnostics {
        var result = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: accountStatus)
        result.latestCompleteBackupAt = localBackups.first?.createdAt
        result.latestCompleteBackupKind = localBackups.first?.kind
        result.backupFailureText = backupFailureText
        return result
    }

    func clearAccountNotice() {
        accountNotice = nil
    }

    /// 图片同步的提示弹过一次就清掉，不反复打扰。
    func clearMediaNotice() {
        mediaNotice = nil
    }

    /// 编译条件决定取值，Debug 构建允许 `-syncProfile` 覆盖。
    /// 编译条件写在 project.yml 的构建配置里；没有定义时按生产文件名运行，等同于改造前的位置。
    private static func resolveProfile() -> SyncProfile {
        #if SYNC_PROFILE_DEVELOPER
        let fallback = SyncProfile.developer
        #elseif SYNC_PROFILE_PRODUCTION
        let fallback = SyncProfile.production
        #else
        let fallback = SyncProfile.production
        #endif
        #if DEBUG
        return SyncProfile.resolve(
            fallback: fallback,
            arguments: ProcessInfo.processInfo.arguments,
            allowOverride: true
        )
        #else
        return fallback
        #endif
    }

    /// 启动时打印一行：当前连的是哪份数据。防误用的第二层，调试时看控制台就能确认。
    private static func logStartup(profile: SyncProfile, syncDisabled: Bool) {
        let database = (try? ModelContainerFactory.storeURL(for: profile))?.path ?? "未知"
        let media = (try? ImageStore.root(for: profile))?.path ?? "未知"
        let container = syncDisabled ? "已停用" : (profile.containerIdentifier ?? "无")
        let environment = syncDisabled ? "已停用" : (profile.environment?.rawValue ?? "无")
        syncLog.notice("SYNC配置 \(profile.rawValue, privacy: .public) 容器 \(container, privacy: .public) 环境 \(environment, privacy: .public) 数据库 \(database, privacy: .public) 图片 \(media, privacy: .public)")
    }

    /// `-syncDisabled` 只给 Debug 用：验证「同一个库带与不带 CloudKit 各打开一次」。
    private static func resolveSyncDisabled() -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-syncDisabled")
        #else
        return false
        #endif
    }

}

extension AppModel {
    static let backupTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
