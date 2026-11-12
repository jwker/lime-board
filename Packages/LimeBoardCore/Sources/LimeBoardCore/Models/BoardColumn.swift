import Foundation
import SwiftData

@Model
nonisolated final class BoardColumn: Archivable, Sortable {
    var id: UUID = UUID()
    var board: Board?
    var name: String = ""
    var sortKey: String = ""
    @Relationship(deleteRule: .nullify, inverse: \Card.column)
    var cards: [Card]? = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var archivedAt: Date?

    init(name: String, sortKey: String, createdAt: Date = .now) {
        self.name = name
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}
