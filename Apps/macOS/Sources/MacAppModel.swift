import LimeBoardCore
import OSLog
import LimeBoardSharedUI
import Foundation
import Observation

/// macOS 主窗口的状态：仓储、首页数据与导航路径。
@MainActor
@Observable
final class MacAppModel {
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
    private(set) var spaces: [SpaceSummary] = []
    private(set) var boardsBySpace: [UUID: [BoardSummary]] = [:]
    let imageStore: ImageStore?
    let images: MediaImages

    /// 导航路径：空表示停在首页，放入看板 id 表示进入了看板页。
    var path: [UUID] = [] {
        didSet { persistLastBoard() }
    }

    init() {
        let profile = Self.resolveProfile()
        let syncDisabled = Self.resolveSyncDisabled()
        self.profile = profile
        self.syncDisabled = syncDisabled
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

    var isLoading: Bool {
        if case .loading = state { return true }
        return false
    }

    // MARK: - 启动

    /// 先查账号归属，再决定用哪份数据开场。
    ///
    /// 顺序是有意的：账号变过时必须先用 `.none` 打开旧库导出备份，成功之后才清空，
    /// 最后才带 CloudKit 打开。反过来的话，新账号的导入会和旧数据混在同一份库里。
    private func prepare() async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetStore") {
            try? ModelContainerFactory.eraseStore(for: profile)
        }

        var disableSync = syncDisabled
        var status: CloudAccountStatus = profile.containerIdentifier == nil ? .notConfigured : .undetermined
        if syncDisabled { status = .disabled }
        var notice: String?

        if let identifier = profile.containerIdentifier, !syncDisabled {
            let accountStatus = await CloudAccount.status(containerIdentifier: identifier)
            status = accountStatus
            syncLog.notice("账号状态 \(accountStatus.displayText, privacy: .public)")
            if accountStatus == .available,
               let current = await CloudAccount.currentUserRecordID(containerIdentifier: identifier) {
                let stored = AccountOwnershipStore.load(for: profile)
                if let stored, stored.userRecordID != current {
                    if let backup = exportBackupBeforeSwitch() {
                        syncLog.error("账号已变化，已备份 \(backup.lastPathComponent, privacy: .public) 后清空本机库")
                        try? ModelContainerFactory.eraseStore(for: profile)
                        try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
                        notice = "本机数据属于上一个 iCloud 账号。已导出备份 \(backup.lastPathComponent)，本机已切换为当前账号的数据。"
                    } else {
                        syncLog.error("账号已变化但备份失败，停用SYNC")
                        disableSync = true
                        status = .disabled
                        notice = "本机数据属于上一个 iCloud 账号，且备份失败。已停用SYNC，避免把旧数据写进当前账号。"
                    }
                } else if stored == nil {
                    try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
                }
            }
        }

        let monitor = SyncStatusMonitor(accountStatus: status, containerIdentifier: profile.containerIdentifier)
        monitor.start(disabled: disableSync || syncDisabled || profile.containerIdentifier == nil)
        #if DEBUG
        if args.contains("-dumpSyncEvents") {
            monitor.onEvent = { syncLog.notice("SYNC事件 \($0, privacy: .public)") }
        }
        #endif
        statusMonitor = monitor

        do {
            let container = try ModelContainerFactory.persistent(for: profile, disableSync: disableSync)
            let repository = SwiftDataBoardRepository(container: container, onWrite: { monitor.noteLocalWrite() })
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? imageStore : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
            state = .ready(repository)
            restoreLastBoard(repository: repository)
            setupMediaSync(repository: repository)
            activity = SyncActivity(container: container)
            dumpHistoryAuthorsIfRequested()
        } catch {
            syncLog.error("打开数据库失败 \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }

        diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: status)
        accountNotice = notice
        if notice != nil {
            // 账号变了，云端那份图片记录属于旧账号，本机名单也要清掉。
            mediaQueue?.resetAfterAccountChange()
        }
        reload()
        dataGeneration += 1
        if args.contains("-openFirstBoard"),
           let first = boardsBySpace.values.first?.first {
            path = [first.id]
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
    private func exportBackupBeforeSwitch() -> URL? {
        guard let container = try? ModelContainerFactory.persistent(for: profile, disableSync: true) else { return nil }
        guard let documents = try? SyncBackup.exportAllBoards(from: SwiftDataBoardRepository(container: container)) else { return nil }
        return try? SyncBackup.write(documents)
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

    var failureMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    func reload() {
        guard let repository else { return }
        spaces = (try? repository.spaceList()) ?? []
        var map: [UUID: [BoardSummary]] = [:]
        for space in spaces {
            map[space.id] = (try? repository.boards(in: space.id)) ?? []
        }
        boardsBySpace = map
    }

    // MARK: - 首页动作

    func renameSpace(_ id: UUID, to name: String) {
        try? repository?.renameSpace(id, to: name)
        reload()
    }

    func createSpace(named name: String) {
        guard let repository else { return }
        _ = try? repository.createSpace(name: name)
        reload()
    }

    func createBoard(named name: String, background: BoardBackground, in spaceID: UUID? = nil) {
        guard let repository else { return }
        guard let target = spaceID ?? spaces.first?.id ?? (try? repository.createSpace(name: "我的空间")) else { return }
        if let boardID = try? repository.createBoard(name: name, in: target, background: background) {
            reload()
            path.append(boardID)
        }
    }

    func toggleStar(_ boardID: UUID) {
        try? repository?.toggleStar(boardID)
        reload()
    }

    // MARK: - 看板页动作

    /// 用户从磁盘选了一张背景图：复制进应用目录、生成模糊底图，再写回看板。
    func setBackgroundImage(from url: URL, for boardID: UUID) {
        guard let store = imageStore, let repository else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let original = try? store.saveOriginal(data, in: .backgrounds) else { return }
        try? store.saveBlurredBackground(data, name: original.name)
        try? repository.setBackground(.image(original.name), for: boardID)
        uploadMedia(name: original.name, folder: .backgrounds)
    }

    func clearBackground(for boardID: UUID) {
        try? repository?.setBackground(.defaultSolid, for: boardID)
    }

    /// 用户选的卡片封面：复制进应用目录、生成缩略图，再写回卡片。
    func setCoverImage(from url: URL, for detail: CardDetailModel) {
        guard let store = imageStore else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecuredResourceIfNeeded() } }
        guard let data = try? Data(contentsOf: url),
              let original = try? store.saveOriginal(data, in: .covers) else { return }
        try? store.saveThumbnail(data, name: original.name)
        detail.setCover(name: original.name, aspect: .wide)
        uploadMedia(name: original.name, folder: .covers)
    }

    /// 存好就传，传不传得上去不影响本机使用。
    private func uploadMedia(name: String, folder: ImageStore.Folder) {
        guard let queue = mediaQueue else { return }
        Task { @MainActor in
            await queue.uploadNow(name: name, folder: folder)
            self.mediaNotice = queue.lastFailure
        }
    }

    /// 记住上次打开的看板：重启后回到那里（需求 17 的第 15 条）。
    ///
    /// 按配置分开记：开发容器与生产容器的看板 id 不是一回事。
    private var lastBoardKey: String { "lastOpenedBoard-\(profile.rawValue)" }

    private func persistLastBoard() {
        let id = path.last
        UserDefaults.standard.set(id?.uuidString, forKey: lastBoardKey)
    }

    /// 回到上次打开的看板。板子已经不存在就留在首页。
    private func restoreLastBoard(repository: any BoardRepository) {
        guard let raw = UserDefaults.standard.string(forKey: lastBoardKey),
              let id = UUID(uuidString: raw),
              (try? repository.board(id)) != nil else { return }
        path = [id]
    }

    /// 图片同步的装配。`local` 配置不连 CloudKit，不建这些东西。
    private func setupMediaSync(repository: any BoardRepository) {
        guard let containerIdentifier = profile.containerIdentifier, let store = imageStore else { return }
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
}

private extension URL {
    func stopAccessingSecuredResourceIfNeeded() {
        stopAccessingSecurityScopedResource()
    }

}

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
