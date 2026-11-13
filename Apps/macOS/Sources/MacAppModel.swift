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
        case ready(SwiftDataBoardRepository)
        case failed(String)
    }

    private(set) var state: State
    let profile: SyncProfile
    /// 以 `.none` 打开同一个数据库，不连 CloudKit。降级阶梯的验证入口，仅 Debug 可由启动参数打开。
    let syncDisabled: Bool
    private(set) var diagnostics: SyncDiagnostics?
    private(set) var accountNotice: String?
    private(set) var spaces: [SpaceSummary] = []
    private(set) var boardsBySpace: [UUID: [BoardSummary]] = [:]
    let imageStore: ImageStore?
    let images: MediaImages

    /// 导航路径：空表示停在首页，放入看板 id 表示进入了看板页。
    var path: [UUID] = []

    init() {
        let profile = Self.resolveProfile()
        let syncDisabled = Self.resolveSyncDisabled()
        self.profile = profile
        self.syncDisabled = syncDisabled
        Self.logStartup(profile: profile, syncDisabled: syncDisabled)
        let store = (try? ImageStore.root(for: profile)).map(ImageStore.init(root:))
        imageStore = store
        images = MediaImages(store: store)
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-resetStore") {
                try? ModelContainerFactory.eraseStore(for: profile)
            }
            let repository = try ModelContainerFactory.makeRepository(for: profile, disableSync: syncDisabled)
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? store : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
            state = .ready(repository)
        } catch {
            syncLog.error("打开数据库失败 \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
        reload()
        Task { await refreshSyncDiagnostics() }
        if ProcessInfo.processInfo.arguments.contains("-openFirstBoard"),
           let first = boardsBySpace.values.first?.first {
            path = [first.id]
        }
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
    }

    /// 启动时打印一行：当前连的是哪份数据。防误用的第二层，调试时看控制台就能确认。
    private static func logStartup(profile: SyncProfile, syncDisabled: Bool) {
        let database = (try? ModelContainerFactory.storeURL(for: profile))?.path ?? "未知"
        let media = (try? ImageStore.root(for: profile))?.path ?? "未知"
        let container = syncDisabled ? "已停用" : (profile.containerIdentifier ?? "无")
        syncLog.notice("SYNC配置 \(profile.rawValue, privacy: .public) 容器 \(container, privacy: .public) 数据库 \(database, privacy: .public) 图片 \(media, privacy: .public)")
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

    /// 读账号状态、刷新诊断字段，并在账号变过时先导出备份再提示。
    func refreshSyncDiagnostics() async {
        if syncDisabled {
            diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: .disabled)
            return
        }
        guard let identifier = profile.containerIdentifier else {
            diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: .notConfigured)
            return
        }
        let status = await CloudAccount.status(containerIdentifier: identifier)
        syncLog.notice("账号状态 \(status.displayText, privacy: .public)")
        if status == .available,
           let current = await CloudAccount.currentUserRecordID(containerIdentifier: identifier) {
            let stored = AccountOwnershipStore.load(for: profile)
            if let stored, stored.userRecordID != current {
                let backup = exportBackup()
                syncLog.error("账号归属不一致，已导出备份 \(backup?.path ?? "失败", privacy: .public)")
                accountNotice = "本机数据属于上一个 iCloud 账号。已导出备份：\(backup?.path ?? "导出失败")"
                try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
            } else if stored == nil {
                try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
            }
        }
        diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: status)
    }

    func clearAccountNotice() {
        accountNotice = nil
    }

    /// 把所有看板导出成一份备份。账号切换可能清空本机库，提示之前先留一份可读副本。
    private func exportBackup() -> URL? {
        guard let repository else { return nil }
        var documents: [BoardExportDocument] = []
        for space in (try? repository.spaceList()) ?? [] {
            for board in (try? repository.boards(in: space.id)) ?? [] {
                guard let data = try? repository.exportBoard(board.id, at: .now),
                      let document = try? BoardExporter.decode(data) else { continue }
                documents.append(document)
            }
        }
        return try? SyncBackup.write(documents)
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

    func archiveSpace(_ id: UUID) {
        try? repository?.archiveSpace(id)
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
    }
}

private extension URL {
    func stopAccessingSecuredResourceIfNeeded() {
        stopAccessingSecurityScopedResource()
    }

}

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
