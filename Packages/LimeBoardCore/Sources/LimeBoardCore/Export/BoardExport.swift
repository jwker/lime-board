import Foundation

/// 导出的 JSON 结构。`schemaVersion` 从第一版就写，格式一旦被外部工具消费就不能无声变化。
public nonisolated struct BoardExportDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var board: ExportBoard
}

public nonisolated struct ExportBoard: Codable, Equatable, Sendable {
    public var name: String
    public var background: ExportBackground
    public var isStarred: Bool
    public var lastOpenedAt: Date?
    public var labels: [ExportLabel]
    public var columns: [ExportColumn]
}

public nonisolated struct ExportBackground: Codable, Equatable, Sendable {
    public var kind: String
    public var colorHex: String?
    public var gradientID: String?
    public var imageName: String?
}

public nonisolated struct ExportLabel: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String
}

public nonisolated struct ExportColumn: Codable, Equatable, Sendable {
    public var name: String
    public var cards: [ExportCard]
}

public nonisolated struct ExportCard: Codable, Equatable, Sendable {
    public var title: String
    public var notes: String
    public var dueDate: Date?
    public var isCompleted: Bool
    public var coverImageName: String?
    public var coverAspect: String?
    public var labelIDs: [UUID]
    public var checklists: [ExportChecklist]
    public var comments: [ExportComment]
}

public nonisolated struct ExportChecklist: Codable, Equatable, Sendable {
    public var title: String
    public var items: [ExportItem]
}

public nonisolated struct ExportItem: Codable, Equatable, Sendable {
    public var text: String
    public var isCompleted: Bool
}

public nonisolated struct ExportComment: Codable, Equatable, Sendable {
    public var body: String
    public var isEdited: Bool
    public var createdAt: Date
    public var updatedAt: Date
}

public nonisolated enum BoardExporter {
    public static let schemaVersion = 1

    public static func encode(_ document: BoardExportDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data) throws -> BoardExportDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BoardExportDocument.self, from: data)
    }

    /// 导出里出现的图片文件名清单，供迁移或校验时逐项核对。
    public static func imageNames(in document: BoardExportDocument) -> [String] {
        var names: Set<String> = []
        if let name = document.board.background.imageName { names.insert(name) }
        for column in document.board.columns {
            for card in column.cards {
                if let name = card.coverImageName { names.insert(name) }
            }
        }
        return names.sorted()
    }
}
