import LimeBoardCore
import OSLog
import LimeBoardSharedUI
import SwiftUI

@main
struct LimeBoardApp: App {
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
        case ready(SwiftDataBoardRepository)
        case failed(String)
    }

    private(set) var state: State
    let imageStore: ImageStore?
    let images: MediaImages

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
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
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
    private static func logStartup(profile: SyncProfile) {
        let database = (try? ModelContainerFactory.storeURL(for: profile))?.path ?? "未知"
        let media = (try? ImageStore.root(for: profile))?.path ?? "未知"
        let container = profile.containerIdentifier ?? "无"
        syncLog.notice("SYNC配置 \(profile.rawValue, privacy: .public) 容器 \(container, privacy: .public) 数据库 \(database, privacy: .public) 图片 \(media, privacy: .public)")
    }

}

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
