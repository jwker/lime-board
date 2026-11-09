import LimeBoardCore
import SwiftUI

/// 一列：列头（名称与卡片数）、卡片列表、底部新建入口。
public struct ColumnView: View {
    public var column: ColumnSummary
    public var cards: [CardSummary]
    public var onOpenCard: (UUID) -> Void
    public var onAddCard: () -> Void
    /// 拖拽回调。为空时卡片只是普通按钮，不参与拖动。
    public var onDrag: ((CardDragRequest) -> Void)?

    public init(
        column: ColumnSummary,
        cards: [CardSummary],
        onOpenCard: @escaping (UUID) -> Void,
        onAddCard: @escaping () -> Void,
        onDrag: ((CardDragRequest) -> Void)? = nil
    ) {
        self.column = column
        self.cards = cards
        self.onOpenCard = onOpenCard
        self.onAddCard = onAddCard
        self.onDrag = onDrag
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: Metrics.cardSpacing) {
                ForEach(cards) { card in
                    Button {
                        onOpenCard(card.id)
                    } label: {
                        CardFace(card: card)
                    }
                    .buttonStyle(.plain)
                    .draggable(containerItemID: card.id)
                    .accessibilityIdentifier("card-\(card.title)")
                }
                    .reorderable(collectionID: column.id)
                }
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.bottom, Metrics.cardSpacing)
            }
            footer
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Metrics.columnCorner))
        // 列有自己的底色，不能继承看板背景给文字指定的深/浅色。
        // 这里必须用 Color.primary，而不是层级样式的 .primary：
        // 后者取的是"当前前景色"的主层级，会跟着看板的白色一起变白。
        .foregroundStyle(Color.primary)
        // 列是一个无障碍容器，UI 测试与 VoiceOver 都按列定位。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("column-\(column.name)")
        .accessibilityLabel(column.name)
        .dragContainer(for: CardDragPayload.self) { ids in
            ids.map(CardDragPayload.init)
        }
        .reorderContainer(for: CardDragPayload.self, itemID: \.id, in: UUID.self) { difference in
            onDrag?(Self.request(sources: difference.sources, destination: difference.destination))
        }
        .dropDestination(for: CardDragPayload.self, isEnabled: onDrag != nil) { items, session in
            let destination = session.reorderDestination(
                for: CardDragPayload.self,
                itemID: \.id,
                in: UUID.self
            ) ?? ReorderDifference<UUID, UUID>.Destination(position: .end, collectionID: column.id)
            onDrag?(Self.request(sources: items.map(\.id), destination: destination))
        }
    }

    /// 把系统给的落点翻译成界面自己的语义，数据层不需要认识 SwiftUI 的类型。
    static func request(
        sources: [UUID],
        destination: ReorderDifference<UUID, UUID>.Destination
    ) -> CardDragRequest {
        let before: UUID?
        switch destination.position {
        case .before(let id): before = id
        case .end: before = nil
        }
        return CardDragRequest(
            cardIDs: sources,
            destinationColumnID: destination.collectionID,
            beforeCardID: before
        )
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(column.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("\(column.cardCount)")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
                .monospacedDigit()
                .accessibilityIdentifier("count-\(column.name)")
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        Button(action: onAddCard) {
            Label("添加卡片", systemImage: "plus")
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }
}
