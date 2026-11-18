import Foundation
import Testing
@testable import LimeBoardCore

@Suite("搜索")
struct SearchTests {

    private func prepared() throws -> (Fixture, [UUID]) {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.setNotes("记得买咖啡豆", of: fixture.cards[0])
        let list = try repository.createChecklist(in: fixture.cards[1], title: "采购")
        _ = try repository.addItem(to: list, text: "草莓两盒")
        _ = try repository.addComment(to: fixture.cards[2], body: "咖啡豆已经买过了")
        return (fixture, [fixture.cards[0], fixture.cards[1], fixture.cards[2]])
    }

    @Test("匹配标题、描述与清单条目")
    func matches() throws {
        let (fixture, ids) = try prepared()
        let repository = fixture.repository

        let byTitle = try repository.search("B", in: fixture.boardID)
        #expect(byTitle.map(\.title) == ["B"])

        let byNotes = try repository.search("咖啡", in: fixture.boardID)
        #expect(byNotes.map(\.cardID) == [ids[0]])
        #expect(byNotes.first?.snippet.contains("咖啡") == true)

        let byItem = try repository.search("草莓", in: fixture.boardID)
        #expect(byItem.map(\.cardID) == [ids[1]])
        #expect(byItem.first?.columnName == "要做")
    }

    @Test("描述是 Markdown 时按渲染后的纯文本匹配")
    func matchesMarkdownDescription() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.setNotes("## 待办\n\n- [x] 买**咖啡豆**", of: fixture.cards[0])

        // 记号不在词里，但词在纯文本里：要能搜到。
        let byWord = try repository.search("咖啡豆", in: fixture.boardID)
        #expect(byWord.map(\.cardID) == [fixture.cards[0]])
        // 片段是纯文本，不带 Markdown 记号。
        #expect(byWord.first?.snippet.contains("**") == false)

        // 搜记号本身搜不到：它不是渲染出来的内容。
        #expect(try repository.search("**", in: fixture.boardID).isEmpty)
    }

    @Test("评论不参与匹配")
    func commentsExcluded() throws {
        let (fixture, _) = try prepared()
        #expect(try fixture.repository.search("已经买过", in: fixture.boardID).isEmpty)
    }

    @Test("空查询返回空结果，归档卡片不出现")
    func edgeCases() throws {
        let (fixture, _) = try prepared()
        let repository = fixture.repository
        #expect(try repository.search("   ", in: fixture.boardID).isEmpty)

        try repository.archiveCard(fixture.cards[0])
        #expect(try repository.search("咖啡", in: fixture.boardID).isEmpty)
    }
}

@Suite("导出")
struct ExportTests {

    @Test("导出的 JSON 包含标签、清单与评论，并可重新解析")
    func exportRoundTrip() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let boardID = fixture.boardID

        try repository.setBackground(.image("bg-1.jpg"), for: boardID)
        let labelID = try repository.createLabel(in: boardID, colorHex: "#FF8800", name: "紧急")
        try repository.toggleLabel(labelID, on: fixture.cards[0])

        let list = try repository.createChecklist(in: fixture.cards[0], title: "采购")
        let item = try repository.addItem(to: list, text: "牛奶")
        try repository.toggleItem(item)
        _ = try repository.addComment(to: fixture.cards[0], body: "先买牛奶")
        try repository.setNotes("备注一条", of: fixture.cards[0])
        try repository.setCover("cover-1.jpg", aspect: .wide, of: fixture.cards[0])

        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let data = try repository.exportBoard(boardID, at: exportedAt)
        let document = try BoardExporter.decode(data)

        #expect(document.schemaVersion == BoardExporter.schemaVersion)
        #expect(document.exportedAt == exportedAt)
        #expect(document.board.name == "看板")
        #expect(document.board.background.kind == "image")
        #expect(document.board.background.imageName == "bg-1.jpg")
        #expect(document.board.labels.map(\.name) == ["紧急"])
        #expect(document.board.columns.map(\.name) == ["要做", "完成"])

        let card = try #require(document.board.columns.first?.cards.first)
        #expect(card.title == "A")
        #expect(card.notes == "备注一条")
        #expect(card.coverImageName == "cover-1.jpg")
        #expect(card.coverAspect == "wide")
        #expect(card.labelIDs == [labelID])
        #expect(card.checklists.first?.items == [ExportItem(text: "牛奶", isCompleted: true)])
        #expect(card.comments.map(\.body) == ["先买牛奶"])

        #expect(BoardExporter.imageNames(in: document) == ["bg-1.jpg", "cover-1.jpg"])
    }

    @Test("归档内容不出现在导出里")
    func archivedExcluded() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.archiveCard(fixture.cards[0])
        try repository.archiveColumn(fixture.doneID)

        let document = try BoardExporter.decode(try repository.exportBoard(fixture.boardID, at: .now))
        #expect(document.board.columns.map(\.name) == ["要做"])
        #expect(document.board.columns.first?.cards.map(\.title) == ["B", "C"])
    }

    @Test("导出顺序与看板顺序一致")
    func order() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.moveCard(fixture.cards[0], to: fixture.todoID, at: 2)

        let document = try BoardExporter.decode(try repository.exportBoard(fixture.boardID, at: .now))
        let titles = document.board.columns.first?.cards.map(\.title) ?? []
        #expect(titles == ["B", "C", "A"])
    }
}
