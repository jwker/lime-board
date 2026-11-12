import Foundation

/// 带 `sortKey` 的对象，可以按排序键参与排序与拖动。
nonisolated protocol Sortable: AnyObject {
    var id: UUID { get }
    var sortKey: String { get set }
}

extension Sortable {
    /// 排序身份：排序键与标识。比较规则见 `SortKey.precedes(_:_:)`。
    var sortIdentity: SortIdentity {
        SortIdentity(key: SortKey(raw: sortKey), id: id)
    }
}
