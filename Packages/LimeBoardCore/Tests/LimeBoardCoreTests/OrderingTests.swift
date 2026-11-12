import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

/// 排序在仓储这一层的表现：落位、增删、归档恢复，以及规模边界。
@Suite("仓储里的排序")
struct OrderingTests {

    // MARK: - 落位

    @Test("拖到最前、最后与中间位置都落对位置")
    func dropPositions() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.moveCard(fixture.cards[2], to: fixture.todoID, at: 0)
        #expect(try fixture.titles(in: fixture.todoID) == ["C", "A", "B"])

        try repository.moveCard(fixture.cards[2], to: fixture.todoID, at: 2)
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "B", "C"])

        try repository.moveCard(fixture.cards[0], to: fixture.todoID, at: 1)
        #expect(try fixture.titles(in: fixture.todoID) == ["B", "A", "C"])
    }

    @Test("跨列拖到中间位置落对位置")
    func crossColumnToMiddle() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        _ = try repository.createCard(title: "D", in: fixture.doneID)
        _ = try repository.createCard(title: "E", in: fixture.doneID)

        try repository.moveCard(fixture.cards[0], to: fixture.doneID, at: 1)
        #expect(try fixture.titles(in: fixture.doneID) == ["D", "A", "E"])
        #expect(try fixture.titles(in: fixture.todoID) == ["B", "C"])
    }

    @Test("归档卡片后其余卡片的顺序不变")
    func archiveKeepsOrder() throws {
        let fixture = try Fixture()
        let repository = fixture.repository

        try repository.archiveCard(fixture.cards[1])
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C"])

        try repository.restore(ObjectRef(.card, fixture.cards[1]))
        #expect(try fixture.titles(in: fixture.todoID) == ["A", "C", "B"])
    }

    @Test("空间、看板、列、标签、清单与清单条目的顺序在增删后保持正确")
    func otherCollectionsKeepOrder() throws {
        let repository = try makeRepository()
        let firstSpace = try repository.createSpace(name: "一")
        _ = try repository.createSpace(name: "二")
        try repository.moveSpace(firstSpace, to: 1)
        #expect(try repository.spaceList().map(\.name) == ["二", "一"])

        let board = try repository.createBoard(name: "看板", in: firstSpace, background: .defaultSolid)
        _ = try repository.createBoard(name: "另一个", in: firstSpace, background: .defaultSolid)
        try repository.moveBoard(board, to: 1)
        #expect(try repository.boards(in: firstSpace).map(\.name) == ["另一个", "看板"])

        let column = try repository.createColumn(name: "列", in: board)
        _ = try repository.createColumn(name: "另一列", in: board)
        try repository.moveColumn(column, to: 1)
        #expect(try repository.columns(in: board).map(\.name) == ["另一列", "列"])

        let card = try repository.createCard(title: "卡", in: column)
        let label = try repository.createLabel(in: board, colorHex: "#111111", name: "标签")
        _ = try repository.createLabel(in: board, colorHex: "#222222", name: "另一个标签")
        try repository.moveLabel(label, to: 1)
        #expect(try repository.labelList(in: board).map(\.name) == ["另一个标签", "标签"])

        let checklist = try repository.createChecklist(in: card, title: "清单")
        _ = try repository.createChecklist(in: card, title: "另一份")
        let item = try repository.addItem(to: checklist, text: "条目")
        _ = try repository.addItem(to: checklist, text: "另一个条目")
        try repository.moveItem(item, to: 1)
        let items = try #require(try repository.cardDetail(card)).checklists.first?.items.map(\.text)
        #expect(items == ["另一个条目", "条目"])
    }

    // MARK: - 键的长度

    @Test("追加卡片时排序键的长度不随卡片数增长")
    func appendedKeyLengthIsConstant() throws {
        let container = try ModelContainerFactory.inMemory()
        let repository = SwiftDataBoardRepository(container: container)
        let spaceID = try repository.createSpace(name: "空间")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "列", in: boardID)

        var lengths: [Int] = []
        for index in 0..<300 {
            _ = try repository.createCard(title: "卡 \(index)", in: columnID)
            if index == 49 || index == 299 {
                let cards = try container.mainContext.fetch(FetchDescriptor<Card>())
                lengths.append(cards.map(\.sortKey.count).max() ?? 0)
            }
        }

        // 追加到末尾时键长恒定：五十张卡与三百张卡的最长键一样长。
        #expect(lengths.count == 2)
        #expect(lengths[0] == lengths[1])
        // 旧格式每追加一张卡就把键接长一位，最长键的长度等于卡片数。
        #expect(lengths[1] < 300)
    }

    @Test("演示数据由现有的种子器重新生成，顺序正确")
    func demoSeederProducesOrderedData() throws {
        let container = try ModelContainerFactory.inMemory()
        let repository = SwiftDataBoardRepository(container: container)
        #expect(try DemoSeeder.seed(into: repository))

        let boards = try repository.boards(in: spaceID(of: repository))
        #expect(boards.count == 1)
        let columns = try repository.columns(in: boards[0].id)
        #expect(columns.map(\.name) == ["要做", "进行中", "完成"])
        let cards = try repository.cards(inColumn: columns[1].id)
        #expect(cards.map(\.title) == ["整理卡片详情页的字段", "看板背景的模糊底图"])
    }

    private func spaceID(of repository: SwiftDataBoardRepository) throws -> UUID {
        try #require(try repository.spaceList().first?.id)
    }

    // MARK: - 规模边界

    /// 造一列 `count` 张卡。数据直接写进模型层，只保存一次，
    /// 避免上千次保存把测试拖慢；断言仍然走仓储接口。
    @MainActor
    private func makeColumn(withCardCount count: Int) throws -> (SwiftDataBoardRepository, UUID, ModelContainer) {
        let container = try ModelContainerFactory.inMemory()
        let repository = SwiftDataBoardRepository(container: container)
        let spaceID = try repository.createSpace(name: "空间")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "列", in: boardID)

        let context = container.mainContext
        let column = try #require(try context.fetch(FetchDescriptor<BoardColumn>()).first { $0.id == columnID })
        var previous: SortKey?
        for index in 0..<count {
            let card = Card(title: "卡 \(index)", sortKey: "", createdAt: .now)
            context.insert(card)
            card.column = column
            previous = try #require(SortKey.between(previous, nil))
            card.sortKey = previous!.raw
        }
        try context.save()
        return (repository, columnID, container)
    }

    @Test("超过一千个元素时重排整组键后顺序仍然正确")
    func resequenceKeepsOrderAtScale() throws {
        let (repository, columnID, container) = try makeColumn(withCardCount: 1100)
        let context = container.mainContext
        // 记下一张不动的卡的键：普通落位只改被移动的那张，整组重排会改所有卡。
        let untouched = try #require(try context.fetch(FetchDescriptor<Card>()).first { $0.title == "卡 0" })
        let keyBefore = untouched.sortKey

        // 在同一个位置反复插入，尾的空间会被用尽，触发整组重排。
        var inserted: [UUID] = []
        for index in 0..<12 {
            let id = try repository.createCard(title: "新卡 \(index)", in: columnID)
            try repository.moveCard(id, to: columnID, at: 600)
            inserted.append(id)
        }

        #expect(untouched.sortKey != keyBefore)

        let cards = try repository.cards(inColumn: columnID)
        #expect(cards.count == 1112)
        // 后插入的排在前面，位置都在第 600 位往后。
        #expect(cards[600..<612].map(\.id) == inserted.reversed())
        // 原有卡片的相对顺序不变。
        #expect(cards.filter { !$0.title.hasPrefix("新卡") }.map(\.title) == (0..<1100).map { "卡 \($0)" })
    }

    @Test("一千个元素以上时反复拖动，顺序仍然正确")
    func manyMovesAtScale() throws {
        let (repository, columnID, _) = try makeColumn(withCardCount: 1100)
        // 用仓储读回真实的卡片标识。
        var ids = try repository.cards(inColumn: columnID).map(\.id)

        for step in 0..<20 {
            let moving = ids[step % ids.count]
            let target = (step * 37) % ids.count
            try repository.moveCard(moving, to: columnID, at: target)
            ids.removeAll { $0 == moving }
            ids.insert(moving, at: min(target, ids.count))
        }

        #expect(try repository.cards(inColumn: columnID).map(\.id) == ids)
    }

    @Test("老格式的键与新格式的键混在一列里时，老键排在新键之前")
    func legacyKeysSortFirst() throws {
        let container = try ModelContainerFactory.inMemory()
        let repository = SwiftDataBoardRepository(container: container)
        let spaceID = try repository.createSpace(name: "空间")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "列", in: boardID)
        let legacy = try repository.createCard(title: "老卡", in: columnID)
        let modern = try repository.createCard(title: "新卡", in: columnID)

        // 模拟老库里的键：把第一张卡的排序键换回老格式。
        let context = container.mainContext
        let card = try #require(try context.fetch(FetchDescriptor<Card>()).first { $0.id == legacy })
        card.sortKey = "V"
        try context.save()

        let cards = try repository.cards(inColumn: columnID)
        #expect(cards.map(\.id) == [legacy, modern])
    }
}
