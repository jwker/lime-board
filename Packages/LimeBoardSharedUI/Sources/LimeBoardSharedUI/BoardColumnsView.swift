import LimeBoardCore
import SwiftUI

/// 一次拖拽请求。写到数据层之前先转成这个语义化的结构，界面不直接算排序键。
public struct CardDragRequest: Hashable, Sendable {
    public var cardIDs: [UUID]
    public var destinationColumnID: UUID
    /// 落在哪张卡片之前；为空表示落到列末尾。
    public var beforeCardID: UUID?

    public init(cardIDs: [UUID], destinationColumnID: UUID, beforeCardID: UUID?) {
        self.cardIDs = cardIDs
        self.destinationColumnID = destinationColumnID
        self.beforeCardID = beforeCardID
    }
}

/// 看板页的列布局。紧凑环境按列翻页，宽屏环境按宽度推导可见列数。
/// 两端的列宽与列数规则相同，差别只在分页行为（技术方案 8.2 与 8.4）。
public struct BoardColumnsView: View {
    public var columns: [ColumnSummary]
    public var cards: (UUID) -> [CardSummary]
    public var onOpenCard: (UUID) -> Void
    public var onAddCard: (UUID) -> Void
    public var onMoveCard: ((CardDragRequest) -> Void)?
    /// 末尾「添加另一个列表」按钮的动作。为空时不显示该按钮。
    public var onAddColumn: (() -> Void)?
    /// 列菜单里「归档该列」的动作，参数是列的 id。为空时菜单不显示这一项。
    public var onArchiveColumn: ((UUID) -> Void)?

    @Environment(\.horizontalSizeClass) private var sizeClass

    public init(
        columns: [ColumnSummary],
        cards: @escaping (UUID) -> [CardSummary],
        onOpenCard: @escaping (UUID) -> Void,
        onAddCard: @escaping (UUID) -> Void,
        onMoveCard: ((CardDragRequest) -> Void)? = nil,
        onAddColumn: (() -> Void)? = nil,
        onArchiveColumn: ((UUID) -> Void)? = nil
    ) {
        self.columns = columns
        self.cards = cards
        self.onOpenCard = onOpenCard
        self.onAddCard = onAddCard
        self.onMoveCard = onMoveCard
        self.onAddColumn = onAddColumn
        self.onArchiveColumn = onArchiveColumn
    }

    public var body: some View {
        if isCompact {
            pagingLayout
        } else {
            adaptiveLayout
        }
    }

    private var isCompact: Bool {
        sizeClass == .compact
    }

    /// 紧凑态：一列占满可视宽度，横向按列翻页。
    private var pagingLayout: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.columnSpacing) {
                ForEach(columns) { column in
                    columnView(column)
                        .containerRelativeFrame(
                            .horizontal,
                            count: 2,
                            span: 2,
                            spacing: Metrics.columnSpacing
                        )
                }
                if let onAddColumn {
                    addColumnButton(action: onAddColumn)
                        .containerRelativeFrame(
                            .horizontal,
                            count: 2,
                            span: 2,
                            spacing: Metrics.columnSpacing
                        )
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .contentMargins(.horizontal, Metrics.boardHorizontalPadding, for: .scrollContent)
        .scrollTargetBehavior(.paging)
    }

    /// 宽屏与 iPad：可见列数 = max(2, 宽度 / 最小列宽)。
    private var adaptiveLayout: some View {
        GeometryReader { proxy in
            let available = proxy.size.width - Metrics.boardHorizontalPadding * 2
            let count = max(2, Int(available / Metrics.columnMinWidth))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.columnSpacing) {
                    ForEach(columns) { column in
                        columnView(column)
                            .containerRelativeFrame(
                                .horizontal,
                                count: count,
                                spacing: Metrics.columnSpacing
                            )
                    }
                    if let onAddColumn {
                        addColumnButton(action: onAddColumn)
                            .containerRelativeFrame(
                                .horizontal,
                                count: count,
                                spacing: Metrics.columnSpacing
                            )
                    }
                }
                .padding(.vertical, 8)
            }
            .contentMargins(.horizontal, Metrics.boardHorizontalPadding, for: .scrollContent)
        }
    }

    private func columnView(_ column: ColumnSummary) -> some View {
        ColumnView(
            column: column,
            cards: cards(column.id),
            onOpenCard: onOpenCard,
            onAddCard: { onAddCard(column.id) },
            onDrag: onMoveCard,
            onArchiveColumn: onArchiveColumn.map { handler in { handler(column.id) } }
        )
    }

    /// 「添加另一个列表」：半透明白底压在看板背景上，文字沿用看板前景色。
    private func addColumnButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("添加另一个列表", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .background(Palette.addColumnSurface, in: RoundedRectangle(cornerRadius: Metrics.columnCorner))
        .accessibilityIdentifier("add-column")
    }
}

extension CardDragRequest {
    /// 把一次拖拽落到数据层。多选拖动时按顺序逐张移动，
    /// 每张都重新算一次目标位置，保证顺序与界面里看到的一致。
    @MainActor
    public func apply(to repository: SwiftDataBoardRepository) throws {
        for cardID in cardIDs {
            let destination = try repository.cards(inColumn: destinationColumnID)
            let index = beforeCardID.flatMap { before in
                destination.firstIndex { $0.id == before }
            } ?? destination.count
            _ = try repository.moveCard(cardID, to: destinationColumnID, at: index)
        }
    }
}

/// 空状态占位，两处复用：没有列、没有卡片。
public struct EmptyStateView: View {
    public var title: String
    public var message: String
    public var actionTitle: String?
    public var action: (() -> Void)?

    public init(title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Color.primary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
