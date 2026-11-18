import Foundation
import Testing
@testable import LimeBoardCore

@MainActor
func makeTransferFixture() throws -> SpaceTransfer {
    let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
    let spaceID = try repository.createSpace(name: "工作")
    let boardID = try repository.createBoard(name: "产品看板", in: spaceID, background: .gradient("meadow"))
    let labelID = try repository.createLabel(in: boardID, colorHex: "#C0559A", name: "紧急")
    let columnID = try repository.createColumn(name: "要做", in: boardID)
    let cardID = try repository.createCard(title: "把分区补上", in: columnID)
    try repository.toggleLabel(labelID, on: cardID)
    try repository.setNotes("描述在这里", of: cardID)
    try repository.setDueDate(Date(timeIntervalSince1970: 1_700_000_000), of: cardID)
    let checklistID = try repository.createChecklist(in: cardID, title: "拆分")
    let itemID = try repository.addItem(to: checklistID, text: "封面")
    try repository.toggleItem(itemID)
    try repository.addComment(to: cardID, body: "先定规则")

    let transfer = SpaceTransfer(repository: repository)
    return transfer
}

@Suite("空间导出")
struct SpaceExportTests {

    @Test("导出的 JSON 明文且结构完整")
    func exportDocument() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let document = try transfer.repository.exportSpace(spaceID, at: Date(timeIntervalSince1970: 0))

        #expect(document.schemaVersion == SpaceExporter.schemaVersion)
        #expect(document.space.name == "工作")
        #expect(document.space.boards.count == 1)

        let board = document.space.boards[0]
        #expect(board.name == "产品看板")
        #expect(board.background.gradientID == "meadow")
        #expect(board.labels.map(\.name) == ["紧急"])

        let card = board.columns[0].cards[0]
        #expect(card.title == "把分区补上")
        #expect(card.notes == "描述在这里")
        #expect(card.labelIDs.count == 1)
        #expect(card.checklists[0].title == "拆分")
        #expect(card.checklists[0].items.map(\.isCompleted) == [true])
        #expect(card.comments.map(\.body) == ["先定规则"])
    }

    @Test("JSON 缩进排版，能直接读")
    func jsonIsReadable() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)
        let text = String(decoding: payload.json, as: UTF8.self)

        #expect(text.contains("\n"))
        #expect(text.contains("\"space\""))
        #expect(text.contains("产品看板"))
    }

    @Test("Markdown 一个看板一个文件，内容完整")
    func markdownPerBoard() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)

        #expect(payload.markdowns.count == 1)
        #expect(payload.markdowns[0].name == "产品看板.md")
        let text = String(decoding: payload.markdowns[0].data, as: UTF8.self)
        #expect(text.contains("# 产品看板"))
        #expect(text.contains("## 要做"))
        #expect(text.contains("### 把分区补上"))
        // 描述存的是 Markdown 源文，直接写出去，不逐行包引用。
        #expect(text.contains("描述在这里"))
        #expect(text.contains("- [x] 封面"))
        #expect(text.contains("先定规则"))
    }

    @Test("导出的 Markdown 保留描述里的块级结构")
    func markdownKeepsBlockStructure() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let boardID = try transfer.repository.boards(in: spaceID).first!.id
        let cardID = try transfer.repository.cards(inColumn: transfer.repository.columns(in: boardID).first!.id).first!.id
        try transfer.repository.setNotes(
            "## 小标题\n\n- [x] 已完成\n\n> 引用",
            of: cardID
        )

        let payload = try transfer.exportSpace(spaceID)
        let text = String(decoding: payload.markdowns[0].data, as: UTF8.self)
        // 结构原样出去：标题、任务列表、引用都还在。
        #expect(text.contains("## 小标题"))
        #expect(text.contains("- [x] 已完成"))
        #expect(text.contains("> 引用"))
    }

    @Test("导出的文件夹里有 JSON、Markdown 与图片目录")
    func writeFolder() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let folder = try transfer.write(payload, into: base)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names.contains("工作.json"))
        #expect(names.contains("产品看板.md"))
    }

    @Test("文件夹名字带空间名与时间戳")
    func folderName() {
        let name = SpaceExporter.folderName(spaceName: "工作", at: Date(timeIntervalSince1970: 0))
        #expect(name.hasPrefix("LimeBoard-工作-"))
        #expect(name.hasSuffix(".json") == false)
    }
}

@Suite("空间导入")
struct SpaceImportTests {

    @Test("导出的内容能导回来")
    func roundTrip() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try transfer.write(payload, into: base)

        let result = try transfer.importSpace(from: folder)
        #expect(result.importedBoards == 1)
        #expect(result.importedCards == 1)
        #expect(result.failedBoards.isEmpty)
        #expect(result.missingImages.isEmpty)

        let spaces = try transfer.repository.spaceList()
        #expect(spaces.count == 2)
        let imported = spaces.first(where: { $0.id == result.spaceID })!
        // 本机已经有叫「工作」的空间，导入的那个自动加序号。
        #expect(imported.name == "工作（1）")

        let boards = try transfer.repository.boards(in: result.spaceID)
        #expect(boards.map(\.name) == ["产品看板"])
        let columns = try transfer.repository.columns(in: boards[0].id)
        #expect(columns.map(\.name) == ["要做"])
        let cards = try transfer.repository.cards(inColumn: columns[0].id)
        #expect(cards.map(\.title) == ["把分区补上"])
        #expect(cards[0].labelCount == 1)
        #expect(cards[0].checklistDone == 1)

        // 描述与评论在卡片详情里。
        let detail = try transfer.repository.cardDetail(cards[0].id)
        #expect(detail?.notes == "描述在这里")
        #expect(detail?.labels.map(\.name) == ["紧急"])
        #expect(detail?.comments.map(\.body) == ["先定规则"])
        #expect(detail?.checklists[0].items.count == 1)
    }

    @Test("导入生成新的 ID，不跟原来的一样")
    func newIdentifiers() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try transfer.write(payload, into: base)

        let result = try transfer.importSpace(from: folder)
        #expect(result.spaceID != spaceID)
        let boards = try transfer.repository.boards(in: result.spaceID)
        let originalBoardID = try transfer.repository.boards(in: spaceID)[0].id
        #expect(boards[0].id != originalBoardID)
    }

    @Test("同名空间自动加序号")
    func duplicateSpaceName() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let payload = try transfer.exportSpace(spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try transfer.write(payload, into: base)

        let result = try transfer.importSpace(from: folder)
        #expect(result.spaceName == "工作（1）")
    }

    @Test("缺图时封面留空，并列出缺哪些图")
    func missingImages() throws {
        let transfer = try makeTransferFixture()
        let spaceID = try transfer.repository.spaceList().first!.id
        let document = try transfer.repository.exportSpace(spaceID, at: .now)
        // 手工造一份提到图片的导出，图片目录里不放。
        var card = document.space.boards[0].columns[0].cards[0]
        card.coverImageName = "missing-cover.jpg"
        var board = document.space.boards[0]
        board.columns[0].cards = [card]
        var space = document.space
        space.boards = [board]
        let documentWithImage = SpaceExportDocument(exportedAt: .now, space: space)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = base.appending(path: "case", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SpaceExporter.encode(documentWithImage)
            .write(to: folder.appending(path: "工作.json", directoryHint: .notDirectory))

        let preview = try transfer.inspect(folder: folder)
        #expect(preview.missingImages == ["missing-cover.jpg"])

        let result = try transfer.importSpace(from: folder)
        #expect(result.missingImages == ["missing-cover.jpg"])
        let boards = try transfer.repository.boards(in: result.spaceID)
        let columns = try transfer.repository.columns(in: boards[0].id)
        let cards = try transfer.repository.cards(inColumn: columns[0].id)
        #expect(cards[0].coverImageName == nil)
    }
}
