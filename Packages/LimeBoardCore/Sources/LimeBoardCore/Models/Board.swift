import Foundation
import SwiftData

@Model
nonisolated final class Board: Archivable, Sortable {
    var id: UUID = UUID()
    var space: Space?
    var name: String = ""
    var sortKey: String = ""
    /// 背景类型以原始字符串存储，取值见 `BoardBackgroundKind`。
    var backgroundKindRaw: String = BoardBackgroundKind.solid.rawValue
    var backgroundColorHex: String?
    var backgroundGradientID: String?
    var backgroundImageName: String?
    var isStarred: Bool = false
    var lastOpenedAt: Date?
    @Relationship(deleteRule: .nullify, inverse: \BoardColumn.board)
    var columns: [BoardColumn]? = []
    @Relationship(deleteRule: .nullify, inverse: \Label.board)
    var labels: [Label]? = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var archivedAt: Date?

    init(
        name: String,
        sortKey: String,
        background: BoardBackground = .defaultSolid,
        createdAt: Date = .now
    ) {
        self.name = name
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
        apply(background)
    }

    var background: BoardBackground {
        get {
            BoardBackground(
                kind: BoardBackgroundKind(rawValue: backgroundKindRaw) ?? .solid,
                colorHex: backgroundColorHex,
                gradientID: backgroundGradientID,
                imageName: backgroundImageName
            )
        }
        set { apply(newValue) }
    }

    private func apply(_ background: BoardBackground) {
        backgroundKindRaw = background.kind.rawValue
        backgroundColorHex = background.colorHex
        backgroundGradientID = background.gradientID
        backgroundImageName = background.imageName
    }
}
