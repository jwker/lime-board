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

        let importedSpaceID = try #require(result.spaceID)
        let spaces = try transfer.repository.spaceList()
        #expect(spaces.count == 2)
        let imported = spaces.first(where: { $0.id == importedSpaceID })!
        // 本机已经有叫「工作」的空间，导入的那个自动加序号。
        #expect(imported.name == "工作（1）")

        let boards = try transfer.repository.boards(in: importedSpaceID)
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
        let importedSpaceID = try #require(result.spaceID)
        #expect(importedSpaceID != spaceID)
        let boards = try transfer.repository.boards(in: importedSpaceID)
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
        let importedSpaceID = try #require(result.spaceID)
        let boards = try transfer.repository.boards(in: importedSpaceID)
        let columns = try transfer.repository.columns(in: boards[0].id)
        let cards = try transfer.repository.cards(inColumn: columns[0].id)
        #expect(cards[0].coverImageName == nil)
    }

    @Test("看板中途失败整板回滚，其他看板继续导入")
    func boardFailureRollsBackWholeBoard() throws {
        let transfer = try makeTransferFixture()
        let originalSpaceID = try transfer.repository.spaceList().first!.id
        let document = try transfer.repository.exportSpace(originalSpaceID, at: .now)
        let goodBoard = document.space.boards[0]
        // 第二块看板：第一列有合法卡片，第二张卡片标题为空会触发失败。
        var badBoard = goodBoard
        badBoard.name = "坏看板"
        badBoard.columns = [
            ExportColumn(name: "第一列", cards: [
                ExportCard(
                    title: "能建出来但会被回滚",
                    notes: "",
                    dueDate: nil,
                    isCompleted: false,
                    coverImageName: nil,
                    coverAspect: nil,
                    labelIDs: [],
                    checklists: [],
                    comments: []
                ),
                ExportCard(
                    title: "   ",
                    notes: "",
                    dueDate: nil,
                    isCompleted: false,
                    coverImageName: nil,
                    coverAspect: nil,
                    labelIDs: [],
                    checklists: [],
                    comments: []
                )
            ])
        ]
        let withBad = SpaceExportDocument(
            exportedAt: .now,
            space: ExportSpace(name: "混合", boards: [goodBoard, badBoard])
        )
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = base.appending(path: "case", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SpaceExporter.encode(withBad)
            .write(to: folder.appending(path: "混合.json", directoryHint: .notDirectory))

        let result = try transfer.importSpace(from: folder)
        #expect(result.importedBoards == 1)
        #expect(result.failedBoards.map(\.boardName) == ["坏看板"])
        let importedSpaceID = try #require(result.spaceID)
        let boards = try transfer.repository.boards(in: importedSpaceID)
        #expect(boards.map(\.name) == ["产品看板"])
        let columns = try transfer.repository.columns(in: boards[0].id)
        #expect(columns.count == 1)
        #expect(try transfer.repository.cards(inColumn: columns[0].id).map(\.title) == ["把分区补上"])
    }

    @Test("所有看板都失败时不留下空空间")
    func allBoardsFailRemovesSpace() throws {
        let transfer = try makeTransferFixture()
        let originalSpaceID = try transfer.repository.spaceList().first!.id
        let document = try transfer.repository.exportSpace(originalSpaceID, at: .now)
        var badBoard = document.space.boards[0]
        badBoard.name = "坏看板"
        badBoard.columns = [
            ExportColumn(name: "第一列", cards: [
                ExportCard(
                    title: "",
                    notes: "",
                    dueDate: nil,
                    isCompleted: false,
                    coverImageName: nil,
                    coverAspect: nil,
                    labelIDs: [],
                    checklists: [],
                    comments: []
                )
            ])
        ]
        let onlyBad = SpaceExportDocument(
            exportedAt: .now,
            space: ExportSpace(name: "全坏", boards: [badBoard])
        )
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = base.appending(path: "case", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SpaceExporter.encode(onlyBad)
            .write(to: folder.appending(path: "全坏.json", directoryHint: .notDirectory))

        let before = try transfer.repository.spaceList().map(\.name)
        let result = try transfer.importSpace(from: folder)
        #expect(result.spaceID == nil)
        #expect(result.importedBoards == 0)
        #expect(result.failedBoards.count == 1)
        #expect(try transfer.repository.spaceList().map(\.name) == before)
    }
}

/// 带附件的一个最小空间：一张卡片，描述与评论里各引用一张图。
@MainActor
struct ImageFixture {
    let transfer: SpaceTransfer
    let store: ImageStore
    let spaceID: UUID
    let cardID: UUID
    let noteName: String
    let commentName: String
    let root: URL
}

@MainActor
func makeImageFixture() throws -> ImageFixture {
    let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
    let root = FileManager.default.temporaryDirectory
        .appending(path: "limeboard-media-\(UUID().uuidString)", directoryHint: .isDirectory)
    let store = ImageStore(root: root)

    let spaceID = try repository.createSpace(name: "工作")
    let boardID = try repository.createBoard(name: "产品看板", in: spaceID, background: .solid("#4E8FD6"))
    let columnID = try repository.createColumn(name: "要做", in: boardID)
    let cardID = try repository.createCard(title: "带图的卡片", in: columnID)

    let note = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .attachments)
    let comment = try store.saveOriginal(
        makeTestImageData(width: 400, height: 300, red: 0.1, green: 0.2, blue: 0.9),
        in: .attachments
    )
    try repository.setNotes(
        "看这张\n\n![图](\(note.name))\n\n外链 ![图](https://example.com/a.png) 不动",
        of: cardID
    )
    try repository.addComment(to: cardID, body: "评论里的图\n\n![图](\(comment.name))")

    return ImageFixture(
        transfer: SpaceTransfer(repository: repository, imageStore: store),
        store: store,
        spaceID: spaceID,
        cardID: cardID,
        noteName: note.name,
        commentName: comment.name,
        root: root
    )
}

@Suite("空间导出与导入：附件")
struct SpaceAttachmentTransferTests {

    @Test("导出的图片名单包含描述与评论里的附件，字节与原图一致")
    func exportIncludesAttachments() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let payload = try fixture.transfer.exportSpace(fixture.spaceID)
        let names = payload.images.map(\.name)
        #expect(names.contains(fixture.noteName))
        #expect(names.contains(fixture.commentName))

        let exported = payload.images.first { $0.name == fixture.noteName }
        let original = try Data(contentsOf: fixture.store.url(for: fixture.noteName, in: .attachments))
        #expect(exported?.data == original)
    }

    @Test("导出的 Markdown 把附件引用改写成 images/ 下的相对路径，其它写法不动")
    func markdownRewritesAttachmentReferences() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let payload = try fixture.transfer.exportSpace(fixture.spaceID)
        let text = String(decoding: payload.markdowns[0].data, as: UTF8.self)

        #expect(text.contains("![图](images/\(fixture.noteName))"))
        #expect(text.contains("![图](images/\(fixture.commentName))"))
        #expect(!text.contains("![图](\(fixture.noteName))"), "裸文件名的引用不该留在导出的 Markdown 里")
        // 外部地址原样留着。
        #expect(text.contains("![图](https://example.com/a.png)"))
        // 正文其余部分不变。
        #expect(text.contains("看这张"))
        #expect(text.contains("外链"))
    }

    @Test("JSON 里的源文保持裸文件名")
    func jsonKeepsRawSource() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let payload = try fixture.transfer.exportSpace(fixture.spaceID)
        let document = try SpaceExporter.decode(payload.json)
        let card = document.space.boards[0].columns[0].cards[0]
        #expect(card.notes.contains("![图](\(fixture.noteName))"))
        #expect(card.comments.map(\.body).contains { $0.contains("![图](\(fixture.commentName))") })
        #expect(!card.notes.contains("images/"))
    }

    @Test("写出来的 images 目录里有附件原图")
    func writtenFolderHasAttachments() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let payload = try fixture.transfer.exportSpace(fixture.spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let folder = try fixture.transfer.write(payload, into: base)
        let images = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "images").path)
        #expect(images.contains(fixture.noteName))
        #expect(images.contains(fixture.commentName))
    }

    @Test("导入之后附件进了本机附件目录，源文里的引用仍然有效")
    func importKeepsAttachments() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let payload = try fixture.transfer.exportSpace(fixture.spaceID)

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try fixture.transfer.write(payload, into: base)

        // 换一套库与图片目录，模拟另一台机器上的导入。
        let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
        let root = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-media-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageStore(root: root)
        let importer = SpaceTransfer(repository: repository, imageStore: store)

        let result = try importer.importSpace(from: folder)
        #expect(result.missingImages.isEmpty)

        let importedSpaceID = try #require(result.spaceID)
        let boards = try repository.boards(in: importedSpaceID)
        let columns = try repository.columns(in: boards[0].id)
        let cards = try repository.cards(inColumn: columns[0].id)
        let detail = try repository.cardDetail(cards[0].id)
        let notes = detail?.notes ?? ""
        let comments = (detail?.comments ?? []).map(\.body)

        let referenced = MarkdownParser.attachmentNames(in: notes)
            + comments.flatMap { MarkdownParser.attachmentNames(in: $0) }
        #expect(referenced.count == 2, "描述与评论里各有一张图，实际是 \(referenced)")
        #expect(referenced.allSatisfy { store.exists($0, in: .attachments) }, "引用指向的文件应该在本机附件目录里")

        let media = Set(try repository.referencedMedia().map(\.name))
        #expect(Set(referenced).isSubset(of: media), "导入的附件应该算进被引用的图片")
    }

    @Test("同一张图既是封面又被描述引用时，导入后两处都找得到文件")
    func sharedImageLandsInBothFolders() throws {
        let fixture = try makeImageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        // 把描述里那张图同时设成封面。
        try fixture.transfer.repository.setCover(fixture.noteName, aspect: .wide, of: fixture.cardID)
        try fixture.transfer.repository.setNotes("![图](\(fixture.noteName))", of: fixture.cardID)

        let payload = try fixture.transfer.exportSpace(fixture.spaceID)
        #expect(payload.images.map(\.name).contains(fixture.noteName))

        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try fixture.transfer.write(payload, into: base)

        let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
        let root = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-import-media-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ImageStore(root: root)
        let importer = SpaceTransfer(repository: repository, imageStore: store)
        let result = try importer.importSpace(from: folder)

        let importedSpaceID = try #require(result.spaceID)
        let boards = try repository.boards(in: importedSpaceID)
        let columns = try repository.columns(in: boards[0].id)
        let card = try repository.cards(inColumn: columns[0].id)[0]
        let detail = try repository.cardDetail(card.id)

        // 封面在 covers 目录里。
        let cover = try #require(detail?.coverImageName)
        #expect(store.exists(cover, in: .covers))
        // 描述里的引用在附件目录里。
        let noteNames = MarkdownParser.attachmentNames(in: detail?.notes ?? "")
        let referenced = try #require(noteNames.first)

        #expect(store.exists(referenced, in: .attachments))
    }
}
