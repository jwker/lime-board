import Foundation

/// 可以被归档的对象。产品不提供删除，收起与恢复都通过 `archivedAt` 表达。
nonisolated protocol Archivable: AnyObject {
    var id: UUID { get }
    var archivedAt: Date? { get set }
    var updatedAt: Date { get set }
}

extension Archivable {
    var isArchived: Bool { archivedAt != nil }
}
