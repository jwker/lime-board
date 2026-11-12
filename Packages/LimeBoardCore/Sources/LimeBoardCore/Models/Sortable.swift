import Foundation

/// 带排序键的对象，可以按排序键参与排序与拖动。
///
/// 排序身份由排序键与标识组成，比较规则见 `SortKey.precedes(_:_:)`。
nonisolated protocol Sortable: AnyObject {
    /// 稳定标识。排序键相同时用它兜底，保证比较是全序。
    var id: UUID { get }
    /// 排序键的原始字符串，格式见 `SortKey`。
    var sortKey: String { get set }
}

extension Sortable {
    /// 排序身份：排序键与标识。比较规则见 `SortKey.precedes(_:_:)`。
    var sortIdentity: SortIdentity {
        SortIdentity(key: SortKey(raw: sortKey), id: id)
    }
}
