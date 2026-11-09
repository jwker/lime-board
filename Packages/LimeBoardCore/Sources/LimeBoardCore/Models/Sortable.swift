import Foundation

/// 带 `sortKey` 的对象，可以按分数索引参与排序与拖动。
nonisolated protocol Sortable: AnyObject {
    var sortKey: String { get set }
}
