import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

@Suite("SYNC活动信号")
@MainActor
struct SyncActivityTests {
    @Test("新容器上计数从零开始，读历史作者不崩")
    func startsAtZero() throws {
        let container = try ModelContainerFactory.inMemory()
        let activity = SyncActivity(container: container)
        #expect(activity.generation == 0)
        #expect(activity.recentAuthors().isEmpty)
    }

    /// 与设计文档 8.3 的退路一致：`authors` 过滤在本机型上不排除本机事务，
    /// 所以默认不过滤，本机写入也会计数。这条测试把事实钉住，防止有人以为过滤生效了。
    @Test("带作者过滤时，本机写入仍然计数")
    func filterDoesNotHideLocalWrites() async throws {
        let container = try ModelContainerFactory.inMemory()
        let activity = SyncActivity(container: container, authors: [SyncActivity.cloudKitImportAuthor])
        let repository = SwiftDataBoardRepository(container: container)

        let before = activity.generation
        _ = try repository.createSpace(name: "工作")
        try await Task.sleep(for: .milliseconds(300))

        #expect(activity.generation > before)
    }

    @Test("不过滤时，本机写入也能被信号看到")
    func localWriteCountsWithoutFilter() async throws {
        let container = try ModelContainerFactory.inMemory()
        let activity = SyncActivity(container: container, authors: [])
        let repository = SwiftDataBoardRepository(container: container)

        let before = activity.generation
        _ = try repository.createSpace(name: "工作")
        try await Task.sleep(for: .milliseconds(300))

        #expect(activity.generation > before)
    }
}
