import Foundation
import SwiftData

@Model
nonisolated final class Card: Archivable, Sortable {
    var id: UUID = UUID()
    var column: BoardColumn?
    var title: String = ""
    var notes: String = ""
    var sortKey: String = ""
    var coverImageName: String?
    /// 报送比例以原始字符串存储，取值见 `CoverAspect`。没有封面时为空。
    var coverAspectRaw: String?
    var dueDate: Date?
    var isCompleted: Bool = false
    @Relationship(deleteRule: .nullify, inverse: \Label.cards)
    var labels: [Label]? = []
    @Relationship(deleteRule: .cascade, inverse: \Checklist.card)
    var checklists: [Checklist]? = []
    @Relationship(deleteRule: .cascade, inverse: \Comment.card)
    var comments: [Comment]? = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var archivedAt: Date?

    init(title: String, sortKey: String, createdAt: Date = .now) {
        self.title = title
        self.sortKey = sortKey
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    var coverAspect: CoverAspect? {
        get { coverAspectRaw.flatMap(CoverAspect.init(rawValue:)) }
        set { coverAspectRaw = newValue?.rawValue }
    }

    /// 卡片正面显示的清单进度：所有清单的合计。
    var checklistProgress: (done: Int, total: Int) {
        let all = (checklists ?? []).flatMap { $0.items ?? [] }
        return (all.filter(\.isCompleted).count, all.count)
    }
}
