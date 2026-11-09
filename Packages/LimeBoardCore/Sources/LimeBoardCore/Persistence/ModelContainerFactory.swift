import Foundation
import SwiftData

/// 模型容器与存储位置的统一入口。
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
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    public static func persistent(at url: URL) throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(url: url))
    }

    /// 生产用的仓储：持久化到默认位置。
    @MainActor
    public static func makeRepository() throws -> SwiftDataBoardRepository {
        SwiftDataBoardRepository(container: try persistent(at: defaultStoreURL()))
    }

    /// 预览与测试用的仓储：内存存储，进程退出即丢弃。
    @MainActor
    public static func makeInMemoryRepository() throws -> SwiftDataBoardRepository {
        SwiftDataBoardRepository(container: try inMemory())
    }

    /// 默认存储文件：Application Support/LimeBoard.store。
    public static func defaultStoreURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appending(path: "LimeBoard.store", directoryHint: .notDirectory)
    }
}
