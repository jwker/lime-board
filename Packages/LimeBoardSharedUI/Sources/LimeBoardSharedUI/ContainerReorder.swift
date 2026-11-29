import SwiftUI

/// 一次容器排序的应用语义：哪个集合、哪几个条目、落在哪个条目之前或末尾。
///
/// 拖拽的第一方 API 只给 `ReorderDifference` 与 `DropSession`，这两个类型不外泄：
/// 容器接线在这一层翻译成这个结构，调用方只认自己的集合 id 与条目 id。
public struct ContainerReorderRequest<ItemID, CollectionID>: Hashable, Sendable
where ItemID: Hashable & Sendable, CollectionID: Hashable & Sendable {
    public var itemIDs: [ItemID]
    public var destinationCollectionID: CollectionID
    /// 落在哪个条目之前；为空表示落在集合末尾。
    public var beforeItemID: ItemID?

    public init(itemIDs: [ItemID], destinationCollectionID: CollectionID, beforeItemID: ItemID?) {
        self.itemIDs = itemIDs
        self.destinationCollectionID = destinationCollectionID
        self.beforeItemID = beforeItemID
    }
}

extension View {
    /// 标记条目可起拖。
    ///
    /// 整块条目可拖就把这一步放在条目上；只有条目里的一块区域可拖，就把这一步放在那块区域上，
    /// 条目本身不必再写一遍。同一个容器里的条目共用容器声明的命名空间。
    public func containerReorderItem<ItemID: Hashable & Sendable>(_ itemID: ItemID) -> some View {
        modifier(ContainerReorderItemModifier(itemID: itemID))
    }

    /// 容器的拖拽排序接线：可拖条目、集合标识、容器与落点都在这里接一次。
    ///
    /// - Parameters:
    ///   - payload: 由被拖条目的 id 生成随拖拽走的数据。只需带 id，不要序列化整块业务模型。
    ///   - onMove: 落下时回调。落点与当前位置相同时的去重由调用方按自己的数据判断。
    ///   - onDragStateChange: 拖拽开始与结束时回调，参数是「是否正在拖」与该次拖拽的条目 id。
    ///     要用它临时改布局、收起子容器时用这一个，不要用系统的 `onDragSessionUpdated`：
    ///     后者在容器拖拽里不触发，挂上去还会让拖拽失效。
    public func containerReorder<Payload, CollectionID>(
        for payloadType: Payload.Type = Payload.self,
        in collectionID: CollectionID,
        isEnabled: Bool = true,
        payload: @escaping (_ itemIDs: [Payload.ID]) -> [Payload],
        onMove: @escaping (ContainerReorderRequest<Payload.ID, CollectionID>) -> Void,
        onDragStateChange: ((_ isDragging: Bool, _ itemIDs: [Payload.ID]) -> Void)? = nil
    ) -> some View
    where Payload: Transferable & Identifiable,
          Payload.ID: Sendable,
          CollectionID: Hashable & Sendable {
        modifier(
            ContainerReorderModifier(
                collectionID: collectionID,
                isEnabled: isEnabled,
                payload: payload,
                onMove: onMove,
                onDragStateChange: onDragStateChange
            )
        )
    }
}

extension DynamicViewContent {
    /// 声明这一组条目属于哪个集合。其余接线在容器的 `containerReorder(...)` 上。
    public func containerReorderable<CollectionID: Hashable & Sendable>(
        collectionID: CollectionID
    ) -> some DynamicViewContent<Self.Data> {
        reorderable(collectionID: collectionID)
    }
}

/// 容器把自己的命名空间放进环境，条目只写 id，不用知道命名空间。
///
/// 嵌套时（列里装卡片）每个容器覆盖自己子树里的值，卡片认内层、列头认外层，
/// 两套排序不会串。系统类型 `Namespace.ID` 不传给调用方。
private struct ContainerReorderNamespaceKey: EnvironmentKey {
    // 命名空间 ID 只是一个不透明的常量，跨隔离读取安全。
    nonisolated(unsafe) static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    fileprivate nonisolated var containerReorderNamespace: Namespace.ID? {
        get { self[ContainerReorderNamespaceKey.self] }
        set { self[ContainerReorderNamespaceKey.self] = newValue }
    }
}

private struct ContainerReorderItemModifier<ItemID: Hashable & Sendable>: ViewModifier {
    let itemID: ItemID

    @Environment(\.containerReorderNamespace) private var namespace

    func body(content: Content) -> some View {
        content.draggable(containerItemID: itemID, containerNamespace: namespace)
    }
}

private struct ContainerReorderModifier<Payload, CollectionID>: ViewModifier
where Payload: Transferable & Identifiable, Payload.ID: Sendable, CollectionID: Hashable & Sendable {
    let collectionID: CollectionID
    let isEnabled: Bool
    let payload: ([Payload.ID]) -> [Payload]
    let onMove: (ContainerReorderRequest<Payload.ID, CollectionID>) -> Void
    let onDragStateChange: ((Bool, [Payload.ID]) -> Void)?

    @Namespace private var namespace
    /// 只在「开始 / 结束」两个时刻通知，投放会话在拖动中会反复回调。
    @State private var dragIsActive = false

    func body(content: Content) -> some View {
        content
            .environment(\.containerReorderNamespace, namespace)
            .dragContainer(for: Payload.self, in: namespace) { ids in
                payload(ids)
            }
            .reorderContainer(
                for: Payload.self,
                itemID: \.id,
                in: CollectionID.self,
                isEnabled: isEnabled
            ) { difference in
                onMove(request(sources: difference.sources, destination: difference.destination))
            }
            .dropDestination(for: Payload.self, isEnabled: isEnabled) { items, session in
                // 落点以会话给的为准；查不到时按本容器末尾处理。
                let destination = session.reorderDestination(
                    for: Payload.self,
                    itemID: \.id,
                    in: CollectionID.self
                ) ?? ReorderDifference<Payload.ID, CollectionID>.Destination(
                    position: .end,
                    collectionID: collectionID
                )
                onMove(request(sources: items.map(\.id), destination: destination))
            }
            // 拖拽状态从落点会话读：拖起时指针就在这个容器里，所以 entering 与开始几乎同时发生。
            .onDropSessionUpdated { session in
                guard let onDragStateChange else { return }
                let ids = session.localSession?.draggedItemIDs(for: Payload.ID.self) ?? []
                switch session.phase {
                case .entering, .active:
                    guard !dragIsActive else { return }
                    dragIsActive = true
                    onDragStateChange(true, ids)
                case .ended, .dataTransferCompleted:
                    guard dragIsActive else { return }
                    dragIsActive = false
                    onDragStateChange(false, ids)
                default:
                    break
                }
            }
    }

    private func request(
        sources: [Payload.ID],
        destination: ReorderDifference<Payload.ID, CollectionID>.Destination
    ) -> ContainerReorderRequest<Payload.ID, CollectionID> {
        let before: Payload.ID?
        switch destination.position {
        case .before(let id): before = id
        case .end: before = nil
        }
        return ContainerReorderRequest(
            itemIDs: sources,
            destinationCollectionID: destination.collectionID,
            beforeItemID: before
        )
    }
}
