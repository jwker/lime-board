import Foundation
import SwiftData

@Model
nonisolated final class Comment {
    var id: UUID = UUID()
    var card: Card?
    var body: String = ""
    var isEdited: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(body: String, createdAt: Date = .now) {
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}
