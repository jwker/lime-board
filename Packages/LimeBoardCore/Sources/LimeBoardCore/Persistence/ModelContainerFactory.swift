import Foundation
import SwiftData

/// 模型容器与存储位置的统一入口。
///
/// SYNC的开启与关闭由 `SyncProfile` 显式决定：`local` 不连 CloudKit，另外两个连各自的
/// 私有库。不要依赖 `ModelConfiguration` 的 `cloudKitDatabase` 默认值——工程一旦带上
/// iCloud capability，默认值 `.automatic` 会让调试数据写进 entitlements 里的第一个容器。
public nonisolated enum ModelContainerFactory {
    public static var schema: Schema {
        Schema([
            Space.self,
            Board.self,
            BoardColumn.self,
            Card.self,
            Label.self,
            Checklist.self,
            ChecklistItem.self,
            Comment.self
        ])
    }

    public static func inMemory() throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    /// 打开指定路径的库。`cloudKitDatabase` 没有默认值，调用方必须说清连不连 CloudKit。
    public static func persistent(
        at url: URL,
        cloudKitDatabase: ModelConfiguration.CloudKitDatabase
    ) throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(url: url, cloudKitDatabase: cloudKitDatabase)
        )
    }

    /// 按SYNC配置打开库：数据库文件与 CloudKit 数据库都由配置决定。
    ///
    /// `disableSync` 用同一个数据库文件、换成 `.none` 打开，是降级阶梯的入口：
    /// 带 CloudKit 的容器建失败时，用户至少还能看到本机数据。
    public static func persistent(
        for profile: SyncProfile,
        disableSync: Bool = false,
        fileManager: FileManager = .default
    ) throws -> ModelContainer {
        try persistent(
            at: storeURL(for: profile, fileManager: fileManager),
            cloudKitDatabase: disableSync ? .none : cloudKitDatabase(for: profile)
        )
    }

    /// 配置对应的 CloudKit 数据库。`local` 用 `.none`，不连。
    static func cloudKitDatabase(for profile: SyncProfile) -> ModelConfiguration.CloudKitDatabase {
        guard let identifier = profile.containerIdentifier else { return .none }
        return .private(identifier)
    }

    /// 配置对应的数据库文件位置。
    public static func storeURL(for profile: SyncProfile, in base: URL) -> URL {
        base.appending(path: profile.databaseFileName, directoryHint: .notDirectory)
    }

    public static func storeURL(for profile: SyncProfile, fileManager: FileManager = .default) throws -> URL {
        try storeURL(for: profile, in: AppStorage.applicationSupport(fileManager: fileManager))
    }

    /// 清空一个配置的数据：数据库三个文件与图片目录。
    ///
    /// 只删当前配置的，另外两份不动——调试构建的 `-resetStore` 不能删掉正式库。
    /// 只给截图与 UI 测试用，生产路径不会调用。
    public static func eraseStore(for profile: SyncProfile, in base: URL) throws {
        let url = storeURL(for: profile, in: base)
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(at: URL(filePath: url.path + suffix))
        }
        try? FileManager.default.removeItem(at: ImageStore.root(for: profile, in: base))
    }

    public static func eraseStore(for profile: SyncProfile, fileManager: FileManager = .default) throws {
        try eraseStore(for: profile, in: AppStorage.applicationSupport(fileManager: fileManager))
    }

    /// 生产用的仓储：持久化到当前配置的位置。
    @MainActor
    public static func makeRepository(
        for profile: SyncProfile,
        disableSync: Bool = false,
        fileManager: FileManager = .default
    ) throws -> SwiftDataBoardRepository {
        SwiftDataBoardRepository(container: try persistent(for: profile, disableSync: disableSync, fileManager: fileManager))
    }

    /// 预览与测试用的仓储：内存存储，进程退出即丢弃。
    @MainActor
    public static func makeInMemoryRepository() throws -> SwiftDataBoardRepository {
        SwiftDataBoardRepository(container: try inMemory())
    }
}
