import SwiftUI
import UniformTypeIdentifiers

/// 拖拽能力的最小验证台：两列、纯文本卡片、没有滚动容器。
/// 用于区分"API 用法不对"与"滚动容器吞手势"这两类原因。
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

    @State private var columns: [UUID: [Item]] = {
        var map: [UUID: [Item]] = [:]
        map[Self.leftID] = [Item(title: "甲"), Item(title: "乙")]
        map[Self.rightID] = [Item(title: "丙")]
        return map
    }()

    static let leftID = UUID()
    static let rightID = UUID()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            columnView(Self.leftID, title: "左列")
            columnView(Self.rightID, title: "右列")
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func columnView(_ columnID: UUID, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(title) \(columns[columnID]?.count ?? 0)")
                .font(.footnote)
                .accessibilityIdentifier("harness-count-\(title)")
            ForEach(columns[columnID] ?? []) { item in
                Text(item.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                    .draggable(containerItemID: item.id)
                    .accessibilityIdentifier("harness-card-\(item.title)")
            }
            .reorderable(collectionID: columnID)
        }
        .dragContainer(for: Item.self) { ids in
            ids.compactMap { id in columns.values.flatMap { $0 }.first { $0.id == id } }
        }
        .padding(10)
        .frame(width: 160, alignment: .top)
        .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("harness-column-\(title)")
        .reorderContainer(for: Item.self, itemID: \.id, in: UUID.self) { difference in
            apply(difference)
        }
        .dropDestination(for: Item.self, isEnabled: true) { dropped, session in
            // 用会话给出的落点信息覆盖 payload 的顺序
            let destination = session.reorderDestination(for: Item.self, itemID: \.id, in: UUID.self)
                ?? ReorderDifference<UUID, UUID>.Destination(position: .end, collectionID: columnID)
            apply(sources: dropped.map(\.id), destination: destination)
        }
    }

    private func apply(_ difference: ReorderDifference<UUID, UUID>) {
        apply(sources: difference.sources, destination: difference.destination)
    }

    private func apply(sources: [UUID], destination: ReorderDifference<UUID, UUID>.Destination) {
        let destinationID = destination.collectionID

        // 先把要移动的条目从各自所在列取出。
        var moved: [Item] = []
        for sourceID in sources {
            for key in Array(columns.keys) {
                guard let index = columns[key]?.firstIndex(where: { $0.id == sourceID }) else { continue }
                if let item = columns[key]?.remove(at: index) { moved.append(item) }
            }
        }

        var target = columns[destinationID] ?? []
        var insertIndex = target.count
        if case .before(let beforeID) = destination.position,
           let index = target.firstIndex(where: { $0.id == beforeID }) {
            insertIndex = index
        }
        target.insert(contentsOf: moved, at: min(insertIndex, target.count))
        columns[destinationID] = target
    }

    private var allItems: [Item] {
        columns.values.flatMap { $0 }
    }
}
