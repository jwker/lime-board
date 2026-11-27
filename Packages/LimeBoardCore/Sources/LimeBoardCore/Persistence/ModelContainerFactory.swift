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
    /// 只删当前配置的，另外两份不动——Debug 构建的 `-resetStore` 不能删掉正式库。
    /// 删完要真的不在了才算成功：换成另一个 iCloud 账号时，残留的库文件会被当成新账号
    /// 的数据推上去，所以调用方依赖这里报错。
    public static func eraseStore(for profile: SyncProfile, in base: URL) throws {
        let url = storeURL(for: profile, in: base)
        for suffix in ["", "-shm", "-wal"] {
            let file = URL(filePath: url.path + suffix)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try FileManager.default.removeItem(at: file)
        }
        let images = ImageStore.root(for: profile, in: base)
        if FileManager.default.fileExists(atPath: images.path) {
            try FileManager.default.removeItem(at: images)
        }
    }

    /// 破坏性操作之前把数据库整份复制一份，返回复制出来的主文件路径。
    ///
    /// 三个文件一起复制：只拿主文件会丢掉 `-wal` 里还没合并的改动。备份留在同
    /// 一个目录，文件名带时间戳，不会被后续启动覆盖。
    @discardableResult
    public static func copyStoreAside(
        for profile: SyncProfile,
        in base: URL,
        at date: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        let source = storeURL(for: profile, in: base)
        let stamp = backupFormatter.string(from: date)
        var copiedMain: URL?
        for fileSuffix in ["", "-wal", "-shm"] {
            let from = URL(filePath: source.path + fileSuffix)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            let to = URL(filePath: source.path + ".bak-\(stamp)" + fileSuffix)
            try? fileManager.removeItem(at: to)
            try fileManager.copyItem(at: from, to: to)
            if fileSuffix.isEmpty { copiedMain = to }
        }
        guard let copiedMain else { throw RepositoryError.notFound("数据库文件") }
        return copiedMain
    }

    @discardableResult
    public static func copyStoreAside(
        for profile: SyncProfile,
        at date: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        try copyStoreAside(
            for: profile,
            in: try AppStorage.applicationSupport(fileManager: fileManager),
            at: date,
            fileManager: fileManager
        )
    }

    /// 备份文件名里的时间戳。与 `SyncBackup` 一样用 UTC 与 POSIX 区域。
    static let backupFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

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
