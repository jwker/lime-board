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
            if ProcessInfo.processInfo.arguments.contains("-dragHarness") {
                DragHarnessView()
            } else {
                HomeView()
                    .environment(model)
            }
        }
    }
}

/// 应用级状态：只负责建立仓储，其余状态由各界面自己持有。
@MainActor
@Observable
final class AppModel {
    enum State {
        case loading
        case ready(SwiftDataBoardRepository)
        case failed(String)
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
    /// 本机数据属于另一个 iCloud 账号时的提示。非空时页面顶部常驻一条提醒。
    private(set) var accountConflict: String?
    /// 账本里还有待上传的对象，本机库却是空的：数据被清掉过。
    private(set) var missedDataNotice: String?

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

    /// 这次运行打开的库是不是真的连着 CloudKit。开关开着但按 `.none` 打开（账号冲突、
    /// 确认不了账号）时为 `false`，界面据此不说「同步到 iCloud 已开」。
    private(set) var syncIsActiveThisRun = false

    var isLoading: Bool {
        if case .loading = state { return true }
        return false
    }

    // MARK: - 启动

    /// 先查账号归属，再决定用哪份数据开场。
    ///
    /// 顺序是有意的：账号变过时必须先用 `.none` 打开旧库导出备份，成功之后才清空，
    /// 最后才带 CloudKit 打开。反过来的话，新账号的导入会和旧数据混在同一份库里。
    ///
    /// 例外是「没确认过的账号变化」：这时**什么都不删**，只换成不连 iCloud 打开。
    /// 删库是破坏性的，没经过用户确认的删库已经造成过一次数据丢失。
    private func prepare() async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetStore") {
            try? ModelContainerFactory.eraseStore(for: profile)
            // 库清掉了，账本留着只会在下次启动时误报「数据可能被清掉过」。
            if let url = PendingUploadLedger.url(for: profile) {
                try? FileManager.default.removeItem(at: url)
            }
        }

        var disableSync = syncDisabled || !isSyncEnabled
        var status: CloudAccountStatus = profile.containerIdentifier == nil ? .notConfigured : .undetermined
        if disableSync { status = .disabled }
        var notice: String?

        if let identifier = profile.containerIdentifier, !disableSync {
            let latest = await CloudAccount.status(containerIdentifier: identifier)
            status = latest
            syncLog.notice("账号状态 \(latest.displayText, privacy: .public)")
            if latest == .available,
               let current = await CloudAccount.currentUserRecordID(containerIdentifier: identifier) {
                accountUserRecordID = current
                let stored = AccountOwnershipStore.load(for: profile)
                if let stored, stored.userRecordID != current {
                    if SyncPreference.pendingAccountSwitch {
                        // 用户确认过：先备份，备份都成功才清空。
                        if let switched = switchToCurrentAccount(current) {
                            notice = switched
                        } else {
                            disableSync = true
                            status = .disabled
                            notice = "切换到当前 iCloud 账号失败，本机数据没有动。为避免把旧数据写进新账号，这次启动不连 iCloud。"
                        }
                    } else {
                        // 默认什么都不动：本机数据保留，只是这次不连 iCloud，等用户自己选。
                        disableSync = true
                        status = .disabled
                        accountConflict = "本机数据属于另一个 iCloud 账号（记录 \(stored.userRecordID.prefix(8))，当前是 \(current.prefix(8))）。为避免把旧数据写进当前账号，这次启动不连 iCloud。本机数据都还在，你可以先导出，或确认后改用当前账号。"
                        syncLog.error("账号归属不一致，已改为不连 iCloud 打开，本机数据未动")
                    }
                } else if stored == nil {
                    try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
                } else {
                    // 归属一致（或已恢复），之前记下的「改用当前账号」作废。
                    SyncPreference.pendingAccountSwitch = false
                }
            } else if AccountOwnershipStore.load(for: profile) != nil, Self.cannotVerifyAccount(latest) {
                // 有归属记录，但这次确认不了当前登录的是哪个账号：不拿本机数据去赌。
                // 确认不了账号时带 CloudKit 打开，万一换了账号，旧数据就会被写进新账号。
                disableSync = true
                status = .disabled
                notice = "这次没能确认当前的 iCloud 账号（\(latest.displayText)）。为了不让本机数据进错账号，这次启动不连 iCloud，本机数据都还在。重启应用或等 iCloud 恢复后再试。"
                syncLog.error("账号无法确认，本次不连 iCloud 打开")
            }
        }
        accountStatus = status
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

    /// 用户确认过换账号：先留两份备份，两件都成功才清空本机。返回给用户看的说明。
    ///
    /// 备份有两层：整库复制（连归档对象一起）与一份 JSON。任何一步失败都中止，
    /// 本机数据原封不动。
    private func switchToCurrentAccount(_ current: String) -> String? {
        SyncPreference.pendingAccountSwitch = false
        guard let storeCopy = try? ModelContainerFactory.copyStoreAside(for: profile) else {
            syncLog.error("换账号前复制数据库失败，未清空")
            return nil
        }
        guard let documents = try? exportLocalDocuments(),
              let json = try? SyncBackup.write(documents) else {
            syncLog.error("换账号前导出JSON失败，未清空")
            return nil
        }
        do {
            try ModelContainerFactory.eraseStore(for: profile)
        } catch {
            syncLog.error("换账号清空本机失败 \(error.localizedDescription, privacy: .public)")
            return nil
        }
        try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
        syncLog.error("已按用户选择切换账号，备份 \(storeCopy.lastPathComponent, privacy: .public) 与 \(json.lastPathComponent, privacy: .public)")
        return "已清空本机并改用当前 iCloud 账号。清空前留了两份备份：整库副本 \(storeCopy.lastPathComponent)，JSON 备份 \(json.lastPathComponent)，都在应用数据目录里。"
    }

    /// 用不连 CloudKit 的容器把本机数据导成文档。只在主容器还没打开时调用。
    private func exportLocalDocuments() throws -> [BoardExportDocument] {
        let container = try ModelContainerFactory.persistent(for: profile, disableSync: true)
        let repository = SwiftDataBoardRepository(container: container)
        return try SyncBackup.exportAllBoards(from: repository)
    }

    /// 冲突时导出本机数据，交给分享面板。用已经打开的仓储，不再另开容器。
    func exportLocalData() -> URL? {
        guard let repository, let documents = try? repository.backupDocuments(at: .now) else { return nil }
        return try? SyncBackup.write(documents)
    }

    /// 冲突时选择「改用当前账号」：只记下来，下次启动执行。
    func requestAccountSwitch() {
        SyncPreference.pendingAccountSwitch = true
        accountNotice = "已记录。下次启动应用时会先把整库复制一份，再清空本机并改用当前 iCloud 账号。"
    }

    func clearAccountConflict() {
        accountConflict = nil
    }

    func clearMissedDataNotice() {
        missedDataNotice = nil
    }

    /// 打开数据库，装上状态监听与图片同步。
    ///
    /// 同步开关切换与「立即同步」都走这里：两种情况都是把同一个数据库重新打开一次，
    /// 区别只是带不带 CloudKit。重开会让 Core Data 的镜像重新 setup，一来一回就把
    /// 两边的变化同步完了。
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
            // 打开之前先留一份今天的整库副本：此刻没有容器开着这个文件，复制是干净的。
            if let backup = StoreBackups.makeDaily(for: profile) {
                syncLog.notice("今日整库副本 \(backup.lastPathComponent, privacy: .public)")
            }
            let container = try ModelContainerFactory.persistent(for: profile, disableSync: disableSync)
            let repository = SwiftDataBoardRepository(container: container, onWrite: { [weak self] changes in
                // 不连 CloudKit 的这次运行没有「待上传」可言，不往账本里记。
                guard let self, !disableSync else { return }
                self.ledger?.record(changes)
                monitor.notePendingUploads(self.ledger?.count ?? 0)
                self.refreshPendingUploads()
            })
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? imageStore : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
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

        diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: accountStatus)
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
        missedDataNotice = "这次启动发现本机库是空的，但账本里还记着 \(pendingUploadCount) 项没上传过的改动。数据可能被清掉过。清空前会留一份整库副本，查一下应用数据目录里的 .bak 文件。"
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

/// 清空本机数据：删掉本机库里的所有记录与图片。
    ///
    /// 云端不动——但同步开着时，这些删除会照常同步上去，等于把云端那份也删了。
    /// 要只清本机，先把同步开关关掉并重启应用。
    func clearLocalData() {
        guard let repository else { return }
        do {
            // 删之前先留一份整库副本：这是用户自己能触发的破坏性操作，也要有后悔药。
            if let copy = try? ModelContainerFactory.copyStoreAside(for: profile) {
                syncLog.notice("清空前已复制整库 \(copy.lastPathComponent, privacy: .public)")
            }
            try repository.eraseAll()
            try imageStore?.removeAll()
            // 本机图片没了，"已经传上去"的名单也得作废。
            mediaQueue?.resetUploadedList()
            // 对象都不在了，账本跟着清：留着只会变成永远清不掉的待上传。
            ledger?.clear()
            statusMonitor?.notePendingUploads(0)
            refreshPendingUploads()
            images.invalidate()
            dataGeneration += 1
            syncLog.notice("已清空本机数据")
        } catch {
            syncLog.error("清空本机数据失败 \(error.localizedDescription, privacy: .public)")
        }
    }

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

    /// 诊断页的刷新按钮：只重读账号状态与字段，不重复账号切换的处理。
    func refreshSyncDiagnostics() async {
        guard !syncDisabled, let identifier = profile.containerIdentifier else {
            diagnostics = SyncDiagnosticsBuilder.make(
                profile: profile,
                accountStatus: syncDisabled ? .disabled : .notConfigured
            )
            return
        }
        let status = await CloudAccount.status(containerIdentifier: identifier)
        diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: status)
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

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
