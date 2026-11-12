import Foundation
import SwiftData

@Model
nonisolated final class Checklist: Sortable {
    var id: UUID = UUID()
    var card: Card?
    var title: String = "清单"
    var sortKey: String = ""
    @Relationship(deleteRule: .cascade, inverse: \ChecklistItem.checklist)
    var items: [ChecklistItem]? = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(title: String, sortKey: String, createdAt: Date = .now) {
        self.title = title
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

@Model
nonisolated final class ChecklistItem: Sortable {
    var id: UUID = UUID()
    var checklist: Checklist?
    var text: String = ""
    var isCompleted: Bool = false
    var sortKey: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(text: String, sortKey: String, createdAt: Date = .now) {
        self.text = text
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}
