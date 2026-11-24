import Foundation

/// 空间导出的 JSON 结构。
///
/// 结构与看板导出同源：看板那一层直接复用 `ExportBoard`，这样同一份数据
/// 既能被程序读回来，也能被人读懂。格式一旦被外部工具消费就不能无声变化，
/// 所以 `schemaVersion` 从第一版就写。
public nonisolated struct SpaceExportDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var space: ExportSpace

    public init(schemaVersion: Int = SpaceExporter.schemaVersion, exportedAt: Date, space: ExportSpace) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.space = space
    }
}

/// 导出的空间。名字与下面的看板列表。
public nonisolated struct ExportSpace: Codable, Equatable, Sendable {
    public var name: String
    public var boards: [ExportBoard]

    public init(name: String, boards: [ExportBoard]) {
        self.name = name
        self.boards = boards
    }
}

/// 导出物里的一个文本文件。Markdown 与 JSON 都用这个装。
public nonisolated struct ExportedTextFile: Sendable, Equatable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

/// 导出物里的一个图片文件。内容是原图。
public nonisolated struct ExportedImageFile: Sendable, Equatable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

/// 一次导出的全部内容。写盘的事交给调用方，核心包只负责把内容凑齐。
public nonisolated struct SpaceExportPayload: Sendable, Equatable {
    /// 空间名。用来给 JSON 和 Markdown 文件命名。
    public var spaceName: String
    /// 导出时间。文件名里的时间戳用它。
    public var exportedAt: Date
    /// 机器读的那一份。
    public var json: Data
    /// 人读的：一个看板一个文件。
    public var markdowns: [ExportedTextFile]
    /// 图片原图。
    public var images: [ExportedImageFile]

    public init(
        spaceName: String,
        exportedAt: Date,
        json: Data,
        markdowns: [ExportedTextFile],
        images: [ExportedImageFile]
    ) {
        self.spaceName = spaceName
        self.exportedAt = exportedAt
        self.json = json
        self.markdowns = markdowns
        self.images = images
    }
}

public nonisolated enum SpaceExporter {
    public static let schemaVersion = 1

    /// 文件名里的时间戳，固定用 UTC 与 POSIX 区域，避免换台设备读出不同名字。
    static let nameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    /// 导出文件夹的名字：`LimeBoard-空间名-时间`。
    public static func folderName(spaceName: String, at date: Date) -> String {
        "LimeBoard-\(spaceName)-\(nameFormatter.string(from: date))"
    }

    public static func encode(_ document: SpaceExportDocument) throws -> Data {
        let encoder = JSONEncoder()
        // 缩进、键排序：导出物是给人看的，也方便用文本工具比对两次导出。
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data) throws -> SpaceExportDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SpaceExportDocument.self, from: data)
    }

    /// 导出物里出现的图片，带各自该去的目录：封面进 covers，背景进 backgrounds，
    /// 描述与评论里的图进 attachments。
    ///
    /// 按「名字 + 目录」去重：同一张图既是封面又被评论引用时，两个目录各要一份，
    /// 导入后两边的引用才都找得到文件。
    static func imageReferences(in document: SpaceExportDocument) -> [ReferencedMedia] {
        var result: [ReferencedMedia] = []
        var seen: Set<ReferencedMedia> = []
        func append(_ name: String, _ folder: ImageStore.Folder) {
            let reference = ReferencedMedia(name: name, folder: folder)
            guard seen.insert(reference).inserted else { return }
            result.append(reference)
        }
        for board in document.space.boards {
            if let name = board.background.imageName { append(name, .backgrounds) }
            for column in board.columns {
                for card in column.cards {
                    if let name = card.coverImageName { append(name, .covers) }
                    for name in MarkdownParser.attachmentNames(in: card.notes) {
                        append(name, .attachments)
                    }
                    for comment in card.comments {
                        for name in MarkdownParser.attachmentNames(in: comment.body) {
                            append(name, .attachments)
                        }
                    }
                }
            }
        }
        return result
    }

    /// 导出物里出现的图片文件名清单，导入前核对缺哪些图用它。
    public static func imageNames(in document: SpaceExportDocument) -> [String] {
        Array(Set(imageReferences(in: document).map(\.name))).sorted()
    }
}
