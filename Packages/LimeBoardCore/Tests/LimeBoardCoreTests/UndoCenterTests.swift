import Foundation
import Testing
@testable import LimeBoardCore

/// 可推进的时钟。撤销中心的生存期不靠真实等待，只靠推进这个时钟。
nonisolated final class MovableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        current = start
    }

    var now: Date {
        lock.withLock { current }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

@Suite("撤销中心")
struct UndoCenterTests {

    @Test("注册动作后成为待撤销动作")
    func register() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let move = try fixture.repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        center.register(.move(move))

        #expect(center.pending == .move(move))
    }

    @Test("注册新动作替换旧动作并重置计时")
    func replace() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let first = try fixture.repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        center.register(.move(first))

        clock.advance(4)
        let second = try fixture.repository.moveCard(fixture.cards[1], to: fixture.doneID, at: 0)
        center.register(.move(second))

        #expect(center.pending == .move(second))

        // 旧动作的到期时间已过，新动作的计时从注册那一刻重新开始。
        clock.advance(2)
        #expect(center.pending == .move(second))
    }

    @Test("超过生存期后没有待撤销动作，撤销也不会执行")
    func expire() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now }, lifespan: 5)

        let move = try fixture.repository.moveCard(fixture.cards[1], to: fixture.doneID, at: 0)
        center.register(.move(move))

        clock.advance(5)

        #expect(center.pending == nil)
        #expect(center.undo() == .failed(.expired))
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C"])
    }

    @Test("撤销拖拽把卡片放回原列原位置")
    func undoMove() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let move = try fixture.repository.moveCard(fixture.cards[1], to: fixture.doneID, at: 0)
        center.register(.move(move))

        #expect(center.undo() == .restored)
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])
        #expect(try fixture.titles(in: fixture.doneID).isEmpty)
    }

    @Test("撤销归档只恢复这一个对象")
    func undoArchive() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        try fixture.repository.archiveColumn(fixture.todoID)
        try fixture.repository.archiveBoard(fixture.boardID)
        center.register(.archive(ObjectRef(.board, fixture.boardID), name: "看板"))

        #expect(center.undo() == .restored)
        #expect(try fixture.repository.board(fixture.boardID)?.archivedAt == nil)
        #expect(try fixture.repository.archivedColumns(in: fixture.boardID).map(\.id) == [fixture.todoID])
    }

    @Test("原列已归档时撤销失败并给出原因")
    func sourceColumnArchived() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let move = try fixture.repository.moveCard(fixture.cards[1], to: fixture.doneID, at: 0)
        center.register(.move(move))
        try fixture.repository.archiveColumn(fixture.todoID)

        #expect(center.undo() == .failed(.sourceColumnArchived))
        #expect(UndoFailure.sourceColumnArchived.message == "无法撤销：原列已归档")
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C"])
    }

    @Test("撤销之后清空待撤销动作")
    func clearAfterUndo() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let move = try fixture.repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        center.register(.move(move))
        _ = center.undo()

        #expect(center.pending == nil)
        #expect(center.undo() == .failed(.expired))
    }

    @Test("清空之后没有待撤销动作")
    func clear() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        let move = try fixture.repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        center.register(.move(move))
        center.clear()

        #expect(center.pending == nil)
        #expect(center.undo() == .failed(.expired))
    }

    @Test("剩余时间跟着动作走，过期后没有剩余时间")
    func remaining() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now }, lifespan: 5)

        #expect(center.remaining == nil)

        let move = try fixture.repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        center.register(.move(move))
        #expect(center.remaining == 5)

        clock.advance(2)
        #expect(center.remaining == 3)

        clock.advance(3)
        #expect(center.remaining == nil)
    }

    @Test("仓储里的改动不会自己变成待撤销动作")
    func remoteChangeDoesNotRegister() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now })

        // 相当于另一端归档了这张卡：数据变了，但撤销中心不该多出一条记录。
        try fixture.repository.archiveCard(fixture.cards[0])

        #expect(center.pending == nil)
        #expect(center.undo() == .failed(.expired))
    }

    @Test("撤销失败不假装成功：动作保留到原过期时间")
    func failedUndoRetainsAction() throws {
        let fixture = try Fixture()
        let clock = MovableClock()
        let center = UndoCenter(repository: fixture.repository, clock: { clock.now }, lifespan: 5)

        center.register(.archive(ObjectRef(.card, UUID()), name: "不存在"))
        let outcome = center.undo()
        #expect(outcome == .failed(.objectMissing))
        // 失败后仍可再试，提示条不会立刻消失。
        #expect(center.pending != nil)
        clock.advance(5)
        #expect(center.pending == nil)
        #expect(center.undo() == .failed(.expired))
    }
}
