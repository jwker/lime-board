import SwiftUI
import UniformTypeIdentifiers

/// 拖拽能力的验证台：一层列、每列一层卡片，两套排序同时存在。
///
/// 用来把几件在正式界面里说不清的事一次测清：
///
/// - 列作为容器条目能否被拖起；拖列与拖卡片两套排序会不会互相干扰。
/// - 起拖区能否分离：卡片上长按起拖的是卡片，列头上长按起拖的是列。
/// - 外层横向滚动容器比屏幕宽，拖到屏幕边缘会不会自动滚动。
/// - 拖动进行中，滚动容器的内容偏移有没有变化（第二根手指能否滚动看这个值）。
///
/// 启动参数 `-dragHarness` 打开；配套测试在 `Tests/iOSUITests` 里。
struct DragHarnessView: View {
    struct Item: Identifiable, Hashable, Codable, Transferable {
        let id: UUID
        var title: String

        init(id: UUID = UUID(), title: String) {
            self.id = id
            self.title = title
        }

        static var transferRepresentation: some TransferRepresentation {
            CodableRepresentation(contentType: .json)
        }
    }

    struct Column: Identifiable {
        let id: UUID
        var name: String
        var items: [Item]
    }

    /// 列拖拽的载荷。与 `Item` 分开：两个容器各认各的类型，卡片与列不会互相接错。
    struct ColumnDragPayload: Identifiable, Hashable, Codable, Transferable {
        let id: UUID

        /// 用系统已声明的 `.data`，与卡片的 `.json` 分开。两个容器共用 `.json` 时，
        /// 落点会拿错载荷解不出来。
        static var transferRepresentation: some TransferRepresentation {
            CodableRepresentation(contentType: .data)
        }
    }

    /// 外层容器只有这一个集合，用看板 id 代表它。
    static let boardID = UUID()

    /// 两层容器各用一个命名空间：嵌套时靠它把「列条目」与「卡片条目」分开。
    @Namespace private var columnDragNamespace
    @Namespace private var cardDragNamespace

    /// 六列、总宽超过 iPad 竖屏，拖到边缘才有内容可滚。
    @State private var columns: [Column] = [
        Column(id: UUID(), name: "左列", items: [Item(title: "甲"), Item(title: "乙")]),
        Column(id: UUID(), name: "右列", items: [Item(title: "丙")]),
        Column(id: UUID(), name: "第三列", items: [Item(title: "丁")]),
        Column(id: UUID(), name: "第四列", items: [Item(title: "戊")]),
        Column(id: UUID(), name: "第五列", items: [Item(title: "己")]),
        Column(id: UUID(), name: "第六列", items: [Item(title: "庚")]),
    ]
    /// 最近一次落下的是哪种条目：`card` 或 `column`。测试用它确认起拖区没有串。
    @State private var lastDropKind = "none"
    /// 滚动容器到达过的最大横向偏移。
    ///
    /// 拖动一旦被容器认领（落下后 `lastDropKind` 变成 `column`），这次手势就不再是
    /// 手指滚屏；此时偏移变大只可能来自边缘自动滚动。第二根手指滚动在手动验证时
    /// 也读这个值。
    @State private var maxScroll: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            diagnostics
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(columns) { column in
                        columnView(column)
                    }
                    .reorderable(collectionID: Self.boardID)
                }
                .padding(12)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x
            } action: { _, newValue in
                maxScroll = max(maxScroll, newValue)
            }
            // 外层容器的载荷是列。内层列容器各自认卡片，两者互不接错。
            .dragContainer(for: ColumnDragPayload.self, in: columnDragNamespace) { ids in
                ids.map(ColumnDragPayload.init)
            }
            .reorderContainer(for: ColumnDragPayload.self, itemID: \.id, in: UUID.self) { difference in
                applyColumn(sources: difference.sources, destination: difference.destination)
            }
            .dropDestination(for: ColumnDragPayload.self, isEnabled: true) { payloads, session in
                let destination = session.reorderDestination(
                    for: ColumnDragPayload.self,
                    itemID: \.id,
                    in: UUID.self
                ) ?? ReorderDifference<UUID, UUID>.Destination(position: .end, collectionID: Self.boardID)
                applyColumn(sources: payloads.map(\.id), destination: destination)
            }
        }
        .padding(12)
    }

    /// 测试要读的三个观测值：列的顺序、最近一次落下的条目种类、滚动容器到达过的最大横向偏移。
    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(columns.map(\.name).joined(separator: ","))
                .accessibilityIdentifier("harness-order")
            Text(lastDropKind)
                .accessibilityIdentifier("harness-drag-kind")
            Text("\(Int(maxScroll))")
                .accessibilityIdentifier("harness-max-scroll")
        }
        .font(.caption2.monospaced())
        .foregroundStyle(.secondary)
    }

    private func columnView(_ column: Column) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(column)
            ScrollView(.vertical) {
                LazyVStack(spacing: 6) {
                    ForEach(column.items) { item in
                        Text(item.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.white)
                            .draggable(containerItemID: item.id, containerNamespace: cardDragNamespace)
                            .accessibilityIdentifier("harness-card-\(item.title)")
                    }
                    .reorderable(collectionID: column.id)
                }
            }
            .frame(maxHeight: 320)
            // 卡片容器只包卡片区：列头留在外层容器里，长按列头起拖的才是列。
            .dragContainer(for: Item.self, in: cardDragNamespace) { ids in
                ids.compactMap { id in columns.flatMap(\.items).first { $0.id == id } }
            }
            .reorderContainer(for: Item.self, itemID: \.id, in: UUID.self) { difference in
                applyCard(sources: difference.sources, destination: difference.destination)
            }
            .dropDestination(for: Item.self, isEnabled: true) { dropped, session in
                let destination = session.reorderDestination(
                    for: Item.self,
                    itemID: \.id,
                    in: UUID.self
                ) ?? ReorderDifference<UUID, UUID>.Destination(position: .end, collectionID: column.id)
                applyCard(sources: dropped.map(\.id), destination: destination)
            }
        }
        .padding(10)
        .frame(width: 240, alignment: .top)
        .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("harness-column-\(column.name)")
    }

    /// 列头是列的唯一起拖区：名称、计数可以按，卡片不在这里。
    private func header(_ column: Column) -> some View {
        HStack(spacing: 8) {
            Text(column.name)
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("harness-header-\(column.name)")
            Spacer(minLength: 0)
            Text("\(column.name) \(column.items.count)")
                .font(.footnote)
                .accessibilityIdentifier("harness-count-\(column.name)")
        }
        .contentShape(Rectangle())
        // 命名空间把列头归给外层容器；卡片走内层容器自己的命名空间，两边不会抢。
        .draggable(containerItemID: column.id, containerNamespace: columnDragNamespace)
    }

    // MARK: - 落下

    private func applyCard(sources: [UUID], destination: ReorderDifference<UUID, UUID>.Destination) {
        lastDropKind = "card"
        let destinationID = destination.collectionID

        // 先把要移动的条目从各自所在列取出。
        var moved: [Item] = []
        for sourceID in sources {
            for index in columns.indices {
                guard let itemIndex = columns[index].items.firstIndex(where: { $0.id == sourceID }) else { continue }
                moved.append(columns[index].items.remove(at: itemIndex))
            }
        }
        guard !moved.isEmpty else { return }
        guard let targetIndex = columns.firstIndex(where: { $0.id == destinationID }) else { return }

        var target = columns[targetIndex].items
        var insertIndex = target.count
        if case .before(let beforeID) = destination.position,
           let index = target.firstIndex(where: { $0.id == beforeID }) {
            insertIndex = index
        }
        target.insert(contentsOf: moved, at: min(insertIndex, target.count))
        columns[targetIndex].items = target
    }

    private func applyColumn(sources: [UUID], destination: ReorderDifference<UUID, UUID>.Destination) {
        lastDropKind = "column"

        var moved: [Column] = []
        for sourceID in sources {
            guard let index = columns.firstIndex(where: { $0.id == sourceID }) else { continue }
            moved.append(columns.remove(at: index))
        }
        guard !moved.isEmpty else { return }

        var insertIndex = columns.count
        if case .before(let beforeID) = destination.position,
           let index = columns.firstIndex(where: { $0.id == beforeID }) {
            insertIndex = index
        }
        columns.insert(contentsOf: moved, at: min(insertIndex, columns.count))
    }
}
