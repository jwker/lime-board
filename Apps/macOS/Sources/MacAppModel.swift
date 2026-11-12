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
    private(set) var spaces: [SpaceSummary] = []
    private(set) var boardsBySpace: [UUID: [BoardSummary]] = [:]
    let imageStore: ImageStore?
    let images: MediaImages

    /// 导航路径：空表示停在首页，放入看板 id 表示进入了看板页。
    var path: [UUID] = []

    init() {
        let profile = Self.resolveProfile()
        Self.logStartup(profile: profile)
        let store = (try? ImageStore.root(for: profile)).map(ImageStore.init(root:))
        imageStore = store
        images = MediaImages(store: store)
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-resetStore") {
                try? ModelContainerFactory.eraseStore(for: profile)
            }
            let repository = try ModelContainerFactory.makeRepository(for: profile)
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? store : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
            state = .ready(repository)
        } catch {
            state = .failed(error.localizedDescription)
        }
        reload()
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
    private static func logStartup(profile: SyncProfile) {
        let database = (try? ModelContainerFactory.storeURL(for: profile))?.path ?? "未知"
        let media = (try? ImageStore.root(for: profile))?.path ?? "未知"
        let container = profile.containerIdentifier ?? "无"
        syncLog.notice("SYNC配置 \(profile.rawValue, privacy: .public) 容器 \(container, privacy: .public) 数据库 \(database, privacy: .public) 图片 \(media, privacy: .public)")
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
