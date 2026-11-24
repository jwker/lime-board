import Foundation
import Testing
@testable import LimeBoardCore

@MainActor
func makeRepository() throws -> SwiftDataBoardRepository {
    SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
}

/// 建一块带两列三卡的看板，返回各部分 id。
@MainActor
struct Fixture {
    let repository: SwiftDataBoardRepository
    let spaceID: UUID
    let boardID: UUID
    let todoID: UUID
    let doneID: UUID
    let cards: [UUID]

    init(repository: SwiftDataBoardRepository = try! makeRepository()) throws {
        self.repository = repository
        spaceID = try repository.createSpace(name: "工作")
        boardID = try repository.createBoard(name: "看板", in: spaceID, background: .gradient("aurora"))
        todoID = try repository.createColumn(name: "要做", in: boardID)
        doneID = try repository.createColumn(name: "完成", in: boardID)
        cards = [
            try repository.createCard(title: "A", in: todoID),
            try repository.createCard(title: "B", in: todoID),
            try repository.createCard(title: "C", in: todoID)
        ]
    }

    func titles(in columnID: UUID) throws -> [String] {
        try repository.cards(inColumn: columnID).map(\.title)
    }
}

@Suite("空间、看板与列")
struct StructureTests {

    @Test("新建后的层级与顺序可读回")
    func hierarchy() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        let spaces = try repository.spaceList()
        #expect(spaces.map(\.name) == ["工作"])
        #expect(spaces.first?.boardCount == 1)

        let boards = try repository.boards(in: fixture.spaceID)
        #expect(boards.map(\.name) == ["看板"])
        #expect(boards.first?.background == .gradient("aurora"))

        let columns = try repository.columns(in: fixture.boardID)
        #expect(columns.map(\.name) == ["要做", "完成"])
        #expect(columns.first?.cardCount == 3)

        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])
    }

    @Test("名称为空时拒绝写入")
    func emptyName() throws {
        let repository = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")
        #expect(throws: RepositoryError.emptyName) {
            try repository.createBoard(name: "   ", in: spaceID, background: .defaultSolid)
        }
    }

    @Test("拖动列改变顺序")
    func moveColumn() throws {
        let fixture = try Fixture()
        try fixture.repository.moveColumn(fixture.doneID, to: 0)
        #expect(try fixture.repository.columns(in: fixture.boardID).map(\.name) == ["完成", "要做"])
    }

    @Test("新建列与看板追加到末尾")
    func appendOrder() throws {
        let repository = try makeRepository()
        let spaceID = try repository.createSpace(name: "S")
        let first = try repository.createBoard(name: "一", in: spaceID, background: .defaultSolid)
        _ = try repository.createBoard(name: "二", in: spaceID, background: .defaultSolid)
        _ = try repository.createBoard(name: "三", in: spaceID, background: .defaultSolid)
        try repository.moveBoard(first, to: 2)
        #expect(try repository.boards(in: spaceID).map(\.name) == ["二", "三", "一"])
    }
}

@Suite("卡片")
struct CardTests {

    @Test("跨列拖动写入新位置并返回原位置")
    func moveAcrossColumns() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        _ = try repository.createCard(title: "D", in: fixture.doneID)

        let move = try repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        #expect(move.sourceColumnID == fixture.todoID)
        #expect(move.sourceIndex == 0)
        #expect(try fixture.titles(in: fixture.doneID) == ["A", "D"])
        #expect(try fixture.titles(in: fixture.todoID) == ["B", "C"])
    }

    @Test("撤销拖拽回到原列原位置")
    func undoMove() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        let move = try repository.moveCard(fixture.cards[1], to: fixture.doneID, at: 0)
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C"])

        _ = try repository.moveCard(move.cardID, to: move.sourceColumnID!, at: move.sourceIndex)
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])
    }

    @Test("移进已归档的列不被仓储拦截")
    func moveIntoArchivedColumn() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.archiveColumn(fixture.doneID)

        // 仓储不检查目标列的归档状态：卡片会被静默移进已归档的列。
        // 撤销拖拽时要把卡片放回原列，所以这一条由撤销中心自己挡。
        _ = try repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 0)
        #expect(try fixture.titles(in: fixture.doneID) == ["A"])
        #expect(try fixture.titles(in: fixture.todoID) == ["B", "C"])
    }

    @Test("同列内改顺序")
    func moveWithinColumn() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        _ = try repository.moveCard(fixture.cards[2], to: fixture.todoID, at: 0)
        #expect(try fixture.titles(in: fixture.todoID) == ["C", "A", "B"])
        _ = try repository.moveCard(fixture.cards[2], to: fixture.todoID, at: 2)
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])
    }

    @Test("连续拖动 300 次后顺序仍然正确")
    func manyMoves() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        var ids = fixture.cards
        for step in 0..<300 {
            let moving = ids[step % ids.count]
            let target = (step * 7) % ids.count
            _ = try repository.moveCard(moving, to: fixture.todoID, at: target)
            ids.removeAll { $0 == moving }
            ids.insert(moving, at: min(target, ids.count))
        }
        let expected = ids
        #expect(try repository.cards(inColumn: fixture.todoID).map(\.id) == expected)
    }

    @Test("到期日、完成状态与封面")
    func cardFields() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let id = fixture.cards[0]

        let due = Date(timeIntervalSince1970: 1_800_000_000)
        try repository.setDueDate(due, of: id)
        try repository.toggleCompleted(id)
        try repository.setCover("cover.jpg", aspect: .square, of: id)

        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == id })
        #expect(card.dueDate == due)
        #expect(card.isCompleted)
        #expect(card.coverImageName == "cover.jpg")
        #expect(card.coverAspect == .square)

        // 移除封面时比例同时清空，避免出现"有图无比例"的状态。
        try repository.setCover(nil, aspect: nil, of: id)
        let cleared = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == id })
        #expect(cleared.coverImageName == nil)
        #expect(cleared.coverAspect == nil)
    }

    @Test("写盘后重新打开容器，数据仍在")
    func persistenceAcrossLaunches() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-\(UUID().uuidString).store", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: url) }

        let cardID: UUID
        do {
            let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.persistent(at: url, cloudKitDatabase: .none))
            let spaceID = try repository.createSpace(name: "工作")
            let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .solid("#123456"))
            let columnID = try repository.createColumn(name: "要做", in: boardID)
            cardID = try repository.createCard(title: "卡片", in: columnID)
        }

        let reopened = SwiftDataBoardRepository(container: try ModelContainerFactory.persistent(at: url, cloudKitDatabase: .none))
        #expect(try reopened.spaceList().map(\.name) == ["工作"])
        let detail = try #require(try reopened.cardDetail(cardID))
        #expect(detail.title == "卡片")
        #expect(detail.columnName == "要做")
    }

    @Test("找不到对象时报 notFound")
    func notFound() throws {
        let repository = try makeRepository()
        #expect(captureRepositoryError {
            try repository.createCard(title: "x", in: UUID())
        } == .notFound("列"))
    }

    @Test("仓储自己持有容器时查询仍然可用")
    func retainsContainer() throws {
        // 回归测试：早先仓储只保存 ModelContext，容器释放后第一次查询就崩。
        let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
        _ = try repository.createSpace(name: "s")
        #expect(try repository.spaceList().count == 1)
    }

    @Test("详情报文包含列名与看板名")
    func detail() throws {
        let fixture = try Fixture()
        let detail = try #require(try fixture.repository.cardDetail(fixture.cards[0]))
        #expect(detail.columnName == "要做")
        #expect(detail.boardName == "看板")
        #expect(detail.isCompleted == false)
    }
}

@Suite("归档与恢复")
struct ArchiveTests {

    @Test("归档卡片后从列中消失，恢复回到原列末尾")
    func archiveCard() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.archiveCard(fixture.cards[1])
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C"])
        #expect(try repository.archivedCards(in: fixture.boardID).map(\.title) == ["B"])

        try repository.restore(ObjectRef(.card, fixture.cards[1]))
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C", "B"])
    }

    @Test("归档列后其卡片随列消失，恢复后回到原列")
    func archiveColumn() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.archiveColumn(fixture.todoID)
        #expect(try repository.columns(in: fixture.boardID).map(\.name) == ["完成"])
        #expect(try repository.archivedColumns(in: fixture.boardID).map(\.name) == ["要做"])

        try repository.restore(ObjectRef(.column, fixture.todoID))
        #expect(try repository.columns(in: fixture.boardID).map(\.name) == ["要做", "完成"])
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])
    }

    @Test("原列已归档时，卡片恢复到第一列")
    func restoreIntoFallbackColumn() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.archiveCard(fixture.cards[0])
        try repository.archiveColumn(fixture.todoID)
        try repository.restore(ObjectRef(.card, fixture.cards[0]))

        #expect(try repository.cards(inColumn: fixture.doneID).map(\.title) == ["A"])
    }

    @Test("归档看板后从空间消失")
    func archiveBoard() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.archiveBoard(fixture.boardID)
        #expect(try repository.boards(in: fixture.spaceID).isEmpty)
        #expect(try repository.archivedBoards(in: fixture.spaceID).map(\.name) == ["看板"])

        try repository.restore(ObjectRef(.board, fixture.boardID))
        #expect(try repository.boards(in: fixture.spaceID).map(\.name) == ["看板"])
    }

    @Test("归档空间后从列表消失")
    func archiveSpace() throws {
        let repository = try makeRepository()
        let id = try repository.createSpace(name: "旧的")
        try repository.archiveSpace(id)
        #expect(try repository.spaceList().isEmpty)
        #expect(try repository.archivedSpaces().map(\.name) == ["旧的"])

        try repository.restore(ObjectRef(.space, id))
        #expect(try repository.spaceList().map(\.name) == ["旧的"])
    }
}


@Suite("被引用的图片")
struct ReferencedMediaTests {

    @Test("评论与描述里的附件算被引用，同一张只出现一次")
    func attachmentsIncluded() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.setNotes("看这张\n\n![图](shared1.jpg)\n\n还有 ![图](notes.jpg)", of: fixture.cards[0])
        _ = try repository.addComment(to: fixture.cards[0], body: "![图](shared1.jpg)")
        _ = try repository.addComment(to: fixture.cards[1], body: "![图](comment.jpg)")

        let referenced = try repository.referencedMedia()
        let names = referenced.map(\.name)
        #expect(names.contains("shared1.jpg"))
        #expect(names.contains("notes.jpg"))
        #expect(names.contains("comment.jpg"))
        #expect(names.filter { $0 == "shared1.jpg" }.count == 1)
        #expect(referenced.filter { $0.name == "notes.jpg" }.map(\.folder) == [.attachments])
    }

    @Test("孤儿清理保留被评论引用的附件，删掉没人引用的")
    func orphanKeepsReferencedAttachment() throws {
        let fixture = try Fixture()
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let keep = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .attachments)
        let drop = try store.saveOriginal(
            makeTestImageData(width: 400, height: 300, red: 0.9, green: 0.1, blue: 0.2),
            in: .attachments
        )
        _ = try fixture.repository.addComment(to: fixture.cards[0], body: "![图](\(keep.name))")

        let referenced = Set(try fixture.repository.referencedMedia().map(\.name))
        let removed = try store.removeOrphans(referenced: referenced, olderThan: 0)

        #expect(removed == 1)
        #expect(store.exists(keep.name, in: .attachments))
        #expect(!store.exists(drop.name, in: .attachments))
    }
}
