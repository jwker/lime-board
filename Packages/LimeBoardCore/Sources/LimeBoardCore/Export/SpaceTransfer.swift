import Foundation

/// 空间导出与导入的服务。
///
/// 导出：把一个空间的内容写成一个文件夹的素材——一份 JSON（给程序读）、
/// 每个看板一个 Markdown（给人读）、一个 images 目录（原图）。
/// 写盘的事交给调用方，这里只把内容凑齐。
///
/// 导入：读一个导出文件夹，在本机新建一个空间。不碰现有数据。
@MainActor
public final class SpaceTransfer {
    let repository: SwiftDataBoardRepository
    private let imageStore: ImageStore?
    private let fileManager: FileManager

    public init(
        repository: SwiftDataBoardRepository,
        imageStore: ImageStore? = nil,
        fileManager: FileManager = .default
    ) {
        self.repository = repository
        self.imageStore = imageStore
        self.fileManager = fileManager
    }

    // MARK: - 导出

    /// 导出一个空间。抛出的内容还没写盘。
    public func exportSpace(_ spaceID: UUID, at date: Date = .now) throws -> SpaceExportPayload {
        let document = try repository.exportSpace(spaceID, at: date)
        let json = try SpaceExporter.encode(document)

        var markdowns: [ExportedTextFile] = []
        var usedNames: Set<String> = []
        for board in document.space.boards {
            let fileName = uniqueName("\(board.name).md", used: &usedNames)
            let markdown = SpaceMarkdownRenderer.render(board)
            markdowns.append(ExportedTextFile(name: fileName, data: Data(markdown.utf8)))
        }

        var images: [ExportedImageFile] = []
        var imageNames: Set<String> = []
        for name in SpaceExporter.imageNames(in: document) {
            guard imageNames.insert(name).inserted else { continue }
            guard let store = imageStore, let data = imageData(named: name, in: store) else { continue }
            images.append(ExportedImageFile(name: name, data: data))
        }

        return SpaceExportPayload(
            spaceName: document.space.name,
            exportedAt: date,
            json: json,
            markdowns: markdowns,
            images: images
        )
    }

    /// 把导出内容写成一个文件夹。返回文件夹位置。
    @discardableResult
    public func write(
        _ payload: SpaceExportPayload,
        into directory: URL,
        at date: Date = .now
    ) throws -> URL {
        let folder = directory.appending(
            path: SpaceExporter.folderName(spaceName: payload.spaceName, at: date),
            directoryHint: .notDirectory
        )
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        var usedJSONNames: Set<String> = []
        let jsonName = uniqueName("\(payload.spaceName).json", used: &usedJSONNames)
        try payload.json.write(to: folder.appending(path: jsonName, directoryHint: .notDirectory), options: .atomic)

        for file in payload.markdowns {
            try file.data.write(
                to: folder.appending(path: file.name, directoryHint: .notDirectory),
                options: .atomic
            )
        }

        if !payload.images.isEmpty {
            let imageFolder = folder.appending(path: "images", directoryHint: .isDirectory)
            try fileManager.createDirectory(at: imageFolder, withIntermediateDirectories: true)
            for file in payload.images {
                try file.data.write(
                    to: imageFolder.appending(path: file.name, directoryHint: .notDirectory),
                    options: .atomic
                )
            }
        }
        return folder
    }

    // MARK: - 导入

    /// 读一个导出文件夹，看看里面有什么。导入前的摘要用它。
    public func inspect(folder: URL) throws -> SpaceImportPreview {
        let jsonURL = try locateJSON(in: folder)
        let document = try SpaceExporter.decode(try Data(contentsOf: jsonURL))
        let imageFolder = folder.appending(path: "images", directoryHint: .isDirectory)
        let available = Set((try? fileManager.contentsOfDirectory(atPath: imageFolder.path)) ?? [])
        let missing = SpaceExporter.imageNames(in: document).filter { !available.contains($0) }
        return SpaceImportPreview(
            spaceName: document.space.name,
            boardCount: document.space.boards.count,
            cardCount: document.space.boards.reduce(0) { $0 + $1.columns.reduce(0) { $0 + $1.cards.count } },
            missingImages: missing
        )
    }

    /// 导入一个导出文件夹，在本机新建一个空间。
    public func importSpace(from folder: URL) throws -> SpaceImportResult {
        let jsonURL = try locateJSON(in: folder)
        let document = try SpaceExporter.decode(try Data(contentsOf: jsonURL))
        let imageFolder = folder.appending(path: "images", directoryHint: .isDirectory)
        let available = Set((try? fileManager.contentsOfDirectory(atPath: imageFolder.path)) ?? [])

        // 图片先落库。文件名是内容哈希，落库后名字会变，所以要记住新旧对应。
        var imageNames: [String: String] = [:]
        var missingImages: [String] = []
        for reference in SpaceExporter.imageReferences(in: document) {
            let name = reference.name
            guard available.contains(name),
                  let store = imageStore,
                  let data = try? Data(contentsOf: imageFolder.appending(path: name, directoryHint: .notDirectory))
            else {
                missingImages.append(name)
                continue
            }
            do {
                let stored = try store.saveOriginal(data, in: reference.folder)
                switch reference.folder {
                case .covers:
                    try? store.saveThumbnail(data, name: stored.name)
                case .backgrounds:
                    try? store.saveBackgroundImage(data, name: stored.name)
                case .thumbnails, .attachments:
                    break
                }
                imageNames[name] = stored.name
            } catch {
                missingImages.append(name)
            }
        }
        missingImages = Array(Set(missingImages)).sorted()

        let spaceName = uniqueSpaceName(document.space.name)
        let spaceID = try repository.createSpace(name: spaceName)

        var failedBoards: [SpaceImportFailure] = []
        var importedBoards = 0
        var importedCards = 0
        for board in document.space.boards {
            do {
                // 每块看板一个事务：中途出错整板回滚，别的看板继续导。
                let count = try repository.performTransaction {
                    try importBoard(board, in: spaceID, imageNames: imageNames)
                }
                importedBoards += 1
                importedCards += count
            } catch {
                failedBoards.append(SpaceImportFailure(boardName: board.name, reason: error.localizedDescription))
            }
        }

        var importedSpaceID: UUID? = spaceID
        if importedBoards == 0, !failedBoards.isEmpty {
            try repository.deleteSpaceIfEmpty(spaceID)
            importedSpaceID = nil
        }

        return SpaceImportResult(
            spaceID: importedSpaceID,
            spaceName: spaceName,
            importedBoards: importedBoards,
            importedCards: importedCards,
            missingImages: missingImages.sorted(),
            failedBoards: failedBoards
        )
    }

    /// 建一个看板及其下面的列、卡片。标签引用重新对应到本机新建的标签。
    @discardableResult
    private func importBoard(_ board: ExportBoard, in spaceID: UUID, imageNames: [String: String]) throws -> Int {
        var background = BoardBackground.defaultSolid
        switch board.background.kind {
        case BoardBackgroundKind.image.rawValue:
            let name = board.background.imageName ?? ""
            background = .image(imageNames[name] ?? name)
        case BoardBackgroundKind.gradient.rawValue:
            background = .gradient(board.background.gradientID ?? "meadow")
        default:
            background = .solid(board.background.colorHex ?? "#4E8FD6")
        }
        let boardID = try repository.createBoard(name: board.name, in: spaceID, background: background)
        if board.isStarred {
            try repository.toggleStar(boardID)
        }
        if let lastOpened = board.lastOpenedAt {
            try repository.setLastOpened(lastOpened, for: boardID)
        }

        // 标签先建好，卡片再按原 ID 找回来。
        var localLabelIDs: [UUID: UUID] = [:]
        for label in board.labels {
            let localID = try repository.createLabel(in: boardID, colorHex: label.colorHex, name: label.name)
            localLabelIDs[label.id] = localID
        }

        var cardCount = 0
        for column in board.columns {
            let columnID = try repository.createColumn(name: column.name, in: boardID)
            for card in column.cards {
                let cardID = try repository.createCard(title: card.title, in: columnID)
                cardCount += 1
                try repository.setNotes(replacingAttachmentNames(in: card.notes, with: imageNames), of: cardID)
                try repository.setDueDate(card.dueDate, of: cardID)
                if card.isCompleted {
                    try repository.toggleCompleted(cardID)
                }
                if let cover = card.coverImageName, let local = imageNames[cover] {
                    try repository.setCover(local, aspect: card.coverAspect.flatMap(CoverAspect.init(rawValue:)), of: cardID)
                }
                for labelID in card.labelIDs {
                    guard let localID = localLabelIDs[labelID] else { continue }
                    try repository.toggleLabel(localID, on: cardID)
                }
                for checklist in card.checklists {
                    let checklistID = try repository.createChecklist(in: cardID, title: checklist.title)
                    for item in checklist.items {
                        let itemID = try repository.addItem(to: checklistID, text: item.text)
                        if item.isCompleted {
                            try repository.toggleItem(itemID)
                        }
                    }
                }
                for comment in card.comments {
                    try repository.addComment(
                        to: cardID,
                        body: replacingAttachmentNames(in: comment.body, with: imageNames)
                    )
                }
            }
        }
        return cardCount
    }

    /// 按名字在图片仓库里找原图。
    ///
    /// 名字是内容哈希，同一张图可能既是封面又被评论引用，所以按目录逐个试，
    /// 取第一个找得到的：封面、背景、附件。
    private func imageData(named name: String, in store: ImageStore) -> Data? {
        for folder in [ImageStore.Folder.covers, .backgrounds, .attachments] {
            let url = store.url(for: name, in: folder)
            if fileManager.fileExists(atPath: url.path), let data = try? Data(contentsOf: url) {
                return data
            }
        }
        return nil
    }

    /// 把源文里的附件名换成落库后的名字。
    ///
    /// 落库会重编码成 JPEG，名字是内容哈希，所以导出的名字与本机的名字可能差一个哈希；
    /// 名字没变就不动。
    private func replacingAttachmentNames(in source: String, with imageNames: [String: String]) -> String {
        MarkdownImageReferences.rewriting(in: source) { destination in
            guard let name = MarkdownParser.attachmentName(from: destination),
                  let local = imageNames[name], local != name else { return nil }
            return local
        }
    }

    /// 在文件夹里找那份 JSON。给的是文件夹就找里面的，给的是 JSON 就直接用。
    private func locateJSON(in folder: URL) throws -> URL {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            throw SpaceTransferError.notFound(folder.lastPathComponent)
        }
        if !isDirectory.boolValue {
            return folder
        }
        let contents = try fileManager.contentsOfDirectory(atPath: folder.path)
        let candidates = contents.filter { $0.hasSuffix(".json") }.sorted()
        guard let name = candidates.first else {
            throw SpaceTransferError.noJSON
        }
        return folder.appending(path: name, directoryHint: .notDirectory)
    }

    /// 文件名重了加「（1）」「（2）」。
    private func uniqueName(_ base: String, used: inout Set<String>) -> String {
        let stem = (base as NSString).deletingPathExtension
        let ext = (base as NSString).pathExtension
        var candidate = base
        var index = 1
        while used.contains(candidate) {
            candidate = ext.isEmpty ? "\(stem)（\(index)）" : "\(stem)（\(index)）.\(ext)"
            index += 1
        }
        used.insert(candidate)
        return candidate
    }

    /// 空间名重了加「（1）」「（2）」。
    private func uniqueSpaceName(_ base: String) -> String {
        let existing = Set((try? repository.spaceList().map(\.name)) ?? [])
        guard existing.contains(base) else { return base }
        var index = 1
        var candidate = "\(base)（\(index)）"
        while existing.contains(candidate) {
            index += 1
            candidate = "\(base)（\(index)）"
        }
        return candidate
    }
}

/// 导入前给用户看的摘要。
public nonisolated struct SpaceImportPreview: Equatable, Sendable {
    public var spaceName: String
    public var boardCount: Int
    public var cardCount: Int
    /// 导出物里提到、但这个文件夹里没有的图片。
    public var missingImages: [String]

    public init(spaceName: String, boardCount: Int, cardCount: Int, missingImages: [String]) {
        self.spaceName = spaceName
        self.boardCount = boardCount
        self.cardCount = cardCount
        self.missingImages = missingImages
    }
}

/// 导入之后的结果。
public nonisolated struct SpaceImportResult: Equatable, Sendable {
    /// 新空间。所有看板都失败时空间被删掉，这里是 `nil`。
    public var spaceID: UUID?
    public var spaceName: String
    public var importedBoards: Int
    public var importedCards: Int
    /// 没找到原图的图片。相关的封面留空。
    public var missingImages: [String]
    /// 没导进去的看板与原因。
    public var failedBoards: [SpaceImportFailure]

    public init(
        spaceID: UUID?,
        spaceName: String,
        importedBoards: Int,
        importedCards: Int,
        missingImages: [String],
        failedBoards: [SpaceImportFailure]
    ) {
        self.spaceID = spaceID
        self.spaceName = spaceName
        self.importedBoards = importedBoards
        self.importedCards = importedCards
        self.missingImages = missingImages
        self.failedBoards = failedBoards
    }
}

/// 一个没导进去的看板。
public nonisolated struct SpaceImportFailure: Equatable, Sendable {
    public var boardName: String
    public var reason: String

    public init(boardName: String, reason: String) {
        self.boardName = boardName
        self.reason = reason
    }
}

public enum SpaceTransferError: LocalizedError {
    case notFound(String)
    case noJSON

    public var errorDescription: String? {
        switch self {
        case .notFound(let name):
            return "找不到「\(name)」"
        case .noJSON:
            return "这个文件夹里没有 JSON 文件"
        }
    }
}
