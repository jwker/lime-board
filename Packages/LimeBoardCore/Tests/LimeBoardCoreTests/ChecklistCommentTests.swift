import Foundation
import Testing
@testable import LimeBoardCore

@Suite("清单")
struct ChecklistTests {

    @Test("多个清单的进度合计到卡片正面")
    func progress() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let cardID = fixture.cards[0]

        let first = try repository.createChecklist(in: cardID, title: "采购")
        let second = try repository.createChecklist(in: cardID, title: "收拾")
        for text in ["肉", "咖啡", "草莓"] { _ = try repository.addItem(to: first, text: text) }
        for text in ["箱子", "证件"] { _ = try repository.addItem(to: second, text: text) }

        let items = try #require(try repository.cardDetail(cardID)).checklists.flatMap(\.items)
        try repository.toggleItem(items[0].id)
        try repository.toggleItem(items[4].id)

        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == cardID })
        #expect(card.checklistDone == 2)
        #expect(card.checklistTotal == 5)
    }

    @Test("条目可以重命名、排序与删除")
    func itemEditing() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let list = try repository.createChecklist(in: fixture.cards[0], title: "清单")
        let a = try repository.addItem(to: list, text: "A")
        let b = try repository.addItem(to: list, text: "B")
        let c = try repository.addItem(to: list, text: "C")

        try repository.renameItem(a, to: "A2")
        try repository.moveItem(c, to: 0)
        try repository.deleteItem(b)

        let items = try #require(try repository.cardDetail(fixture.cards[0]))
            .checklists.first?.items.map(\.text)
        #expect(items == ["C", "A2"])
    }

    @Test("删除清单连同条目一起移除")
    func deleteChecklist() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let list = try repository.createChecklist(in: fixture.cards[0], title: "清单")
        _ = try repository.addItem(to: list, text: "A")

        try repository.deleteChecklist(list)
        let detail = try #require(try repository.cardDetail(fixture.cards[0]))
        #expect(detail.checklists.isEmpty)
    }

    @Test("清单数量上限")
    func limit() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        for index in 0..<RepositoryLimits.checklistsPerCard {
            _ = try repository.createChecklist(in: fixture.cards[0], title: "\(index)")
        }
        #expect(isLimitReached {
            try repository.createChecklist(in: fixture.cards[0], title: "多")
        })
    }
}

@Suite("评论")
struct CommentTests {

    @Test("评论按时间正序返回，后评论的在下方，编辑后标记已编辑")
    func comments() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let cardID = fixture.cards[0]
        let first = try repository.addComment(to: cardID, body: "第一条")
        try repository.addComment(to: cardID, body: "第二条")
        try repository.editComment(first, body: "第一条（改）")

        let comments = try #require(try repository.cardDetail(cardID)).comments
        #expect(comments.count == 2)
        #expect(comments.first?.body == "第一条（改）")
        #expect(comments.last?.body == "第二条")
        #expect(comments.first?.isEdited == true)
    }

    @Test("评论可以删除，不进归档")
    func deleteComment() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let id = try repository.addComment(to: fixture.cards[0], body: "临时")
        try repository.deleteComment(id)
        #expect(try #require(try repository.cardDetail(fixture.cards[0])).comments.isEmpty)
        #expect(try repository.archivedCards(in: fixture.boardID).isEmpty)
    }

    @Test("卡片正面的评论数量")
    func commentCount() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        _ = try repository.addComment(to: fixture.cards[0], body: "a")
        _ = try repository.addComment(to: fixture.cards[0], body: "b")
        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(card.commentCount == 2)
    }
}
