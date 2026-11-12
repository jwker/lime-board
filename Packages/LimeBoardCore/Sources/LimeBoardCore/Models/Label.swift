import Foundation
import SwiftData

@Model
nonisolated final class Label: Archivable, Sortable {
    var id: UUID = UUID()
    var board: Board?
    var name: String = ""
    var colorHex: String = "#3E8E68"
    var sortKey: String = ""
    /// 反向关系在 `Card.labels` 上声明。
    var cards: [Card]? = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var archivedAt: Date?

    init(name: String, colorHex: String, sortKey: String, createdAt: Date = .now) {
        self.name = name
        self.colorHex = colorHex
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}
