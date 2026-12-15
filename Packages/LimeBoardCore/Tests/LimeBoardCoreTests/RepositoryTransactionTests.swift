import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

@MainActor
private final class PersistControl {
    var shouldFailPersist = false
    var shouldFailRollback = false
    var persistCount = 0
    var rollbackCount = 0
}

@Suite("仓储事务与回滚")
@MainActor
struct RepositoryTransactionTests {
    private func makeControlledRepository() throws -> (
        repository: SwiftDataBoardRepository,
        container: ModelContainer,
        control: PersistControl,
        writes: () -> [[SyncChange]]
    ) {
        let container = try ModelContainerFactory.inMemory()
        let control = PersistControl()
        var recorded: [[SyncChange]] = []
        let repository = SwiftDataBoardRepository(
            container: container,
            onWrite: { recorded.append($0) },
            persist: { context in
                control.persistCount += 1
                if control.shouldFailPersist { throw CocoaError(.fileWriteUnknown) }
                try context.save()
            },
            rollback: { context in
                control.rollbackCount += 1
                if control.shouldFailRollback { throw CocoaError(.fileWriteUnknown) }
                context.rollback()
            }
        )
        return (repository, container, control, { recorded })
    }

    @Test("保存失败时回滚，数据保持改动前状态且不触发 onWrite")
    func saveFailureRollsBack() throws {
        let (repository, _, control, writes) = try makeControlledRepository()
        _ = try repository.createSpace(name: "原来")
        let writesBefore = writes().count

        control.shouldFailPersist = true
        #expect(captureRepositoryError {
            _ = try repository.createSpace(name: "新空间")
        } == .saveFailed)

        #expect(control.rollbackCount == 1)
        #expect(try repository.spaceList().map(\.name) == ["原来"])
        #expect(writes().count == writesBefore)

        // 回滚后仓储还能继续用。
        control.shouldFailPersist = false
        _ = try repository.createSpace(name: "恢复后")
        #expect(try repository.spaceList().map(\.name) == ["原来", "恢复后"])
    }

    @Test("回滚本身失败后拒绝后续写入")
    func rollbackFailureMakesRepositoryUnusable() throws {
        let (repository, _, control, _) = try makeControlledRepository()
        _ = try repository.createSpace(name: "原来")

        control.shouldFailPersist = true
        control.shouldFailRollback = true
        #expect(captureRepositoryError {
            _ = try repository.createSpace(name: "失败")
        } == .saveFailed)

        control.shouldFailPersist = false
        control.shouldFailRollback = false
        #expect(captureRepositoryError {
            _ = try repository.createSpace(name: "再也不行")
        } == .saveFailed)
    }

    @Test("事务提交只落盘一次、只算一次改动")
    func transactionCommitsOnce() throws {
        let (repository, _, control, writes) = try makeControlledRepository()
        let spaceID = try repository.createSpace(name: "事务空间")
        let beforeSaves = control.persistCount
        let beforeWrites = writes().count

        let boardID = try repository.performTransaction {
            let boardID = try repository.createBoard(name: "事务看板", in: spaceID, background: .defaultSolid)
            _ = try repository.createColumn(name: "列", in: boardID)
            return boardID
        }

        #expect(try repository.boards(in: spaceID).map(\.id) == [boardID])
        #expect(control.persistCount == beforeSaves + 1)
        #expect(writes().count == beforeWrites + 1)
        let kinds = Set(writes().last?.map(\.kind) ?? [])
        #expect(kinds.isSuperset(of: [.board, .column]))
    }

    @Test("事务中途抛错整段回滚，不留半成品")
    func transactionFailureRollsBackEverything() throws {
        let (repository, _, control, writes) = try makeControlledRepository()
        let spaceID = try repository.createSpace(name: "原来")
        let writesBefore = writes().count

        #expect(throws: RepositoryError.emptyName) {
            try repository.performTransaction {
                _ = try repository.createBoard(name: "半成品", in: spaceID, background: .defaultSolid)
                _ = try repository.createSpace(name: "   ")
            }
        }

        #expect(try repository.boards(in: spaceID).isEmpty)
        #expect(try repository.spaceList().map(\.name) == ["原来"])
        #expect(writes().count == writesBefore)
        #expect(control.rollbackCount >= 1)
    }

    @Test("嵌套事务吞掉错误也会污染外层，外层不能提交")
    func nestedFailurePoisonsOuterTransaction() throws {
        let (repository, _, _, _) = try makeControlledRepository()

        #expect(captureRepositoryError {
            try repository.performTransaction {
                _ = try repository.createSpace(name: "外层")
                do {
                    try repository.performTransaction {
                        throw RepositoryError.emptyName
                    }
                } catch {
                    // 调用方以为吞掉内层错误就能继续：外层必须拒绝提交。
                }
                _ = try repository.createSpace(name: "继续")
            }
        } == .saveFailed)

        #expect(try repository.spaceList().isEmpty)
    }

    @Test("事务提交失败整段回滚")
    func transactionCommitFailureRollsBack() throws {
        let (repository, _, control, writes) = try makeControlledRepository()
        let spaceID = try repository.createSpace(name: "原来")
        let writesBefore = writes().count

        control.shouldFailPersist = true
        #expect(captureRepositoryError {
            try repository.performTransaction {
                _ = try repository.createBoard(name: "要提交的看板", in: spaceID, background: .defaultSolid)
            }
        } == .saveFailed)

        #expect(try repository.boards(in: spaceID).isEmpty)
        #expect(writes().count == writesBefore)
        #expect(control.rollbackCount >= 1)
    }

    @Test("事务里让出 run loop 不会被自动保存")
    func autosaveDisabledDuringTransaction() throws {
        let (repository, container, _, _) = try makeControlledRepository()

        let spaceID = try repository.performTransaction {
            let id = try repository.createSpace(name: "未提交")
            // 让主线程 run loop 跑一圈；autosaveEnabled 若为 true，这里会被自动保存。
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            let otherContext = ModelContext(container)
            let seen = try otherContext.fetch(FetchDescriptor<Space>())
            #expect(seen.isEmpty)
            return id
        }

        #expect(try repository.spaceList().map(\.id) == [spaceID])
        let otherContext = ModelContext(container)
        #expect(try otherContext.fetch(FetchDescriptor<Space>()).map(\.id) == [spaceID])
    }

    @Test("插入、修改、删除与关联改动一起回滚")
    func allChangeKindsRollBack() throws {
        let container = try ModelContainerFactory.inMemory()
        var failNext = false
        let repository = SwiftDataBoardRepository(
            container: container,
            persist: { context in
                if failNext { throw CocoaError(.fileWriteUnknown) }
                try context.save()
            }
        )
        let spaceID = try repository.createSpace(name: "空间")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "列", in: boardID)
        let cardID = try repository.createCard(title: "卡片", in: columnID)
        let labelID = try repository.createLabel(in: boardID, colorHex: "#123456", name: "标签")
        try repository.toggleLabel(labelID, on: cardID)
        try repository.addComment(to: cardID, body: "评论")

        failNext = true
        #expect(throws: RepositoryError.saveFailed) {
            try repository.performTransaction {
                _ = try repository.createCard(title: "新卡片", in: columnID)
                try repository.renameColumn(columnID, to: "改名")
                try repository.deleteComment(
                    repository.cardDetail(cardID)?.comments.first?.id ?? UUID()
                )
                try repository.toggleLabel(labelID, on: cardID)
            }
        }

        failNext = false
        #expect(try repository.columns(in: boardID).map(\.name) == ["列"])
        #expect(try repository.cards(inColumn: columnID).map(\.title) == ["卡片"])
        let detail = try #require(try repository.cardDetail(cardID))
        #expect(detail.comments.count == 1)
        #expect(detail.labels.count == 1)
    }
}
