import Foundation
import SwiftData

@Model
nonisolated final class Space: Archivable, Sortable {
    var id: UUID = UUID()
    var name: String = ""
    var sortKey: String = ""
    @Relationship(deleteRule: .nullify, inverse: \Board.space)
    var boards: [Board]? = []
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
