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

/// 列布局的三种取值。
/// `automatic` 按尺寸类决定（iPhone 紧凑态、iPad 与 macOS 按宽度推导），
/// `compact` 与 `expanded` 是 iPhone 上用户手动切换的两种视图。
public enum BoardColumnsMode: String, Sendable, CaseIterable {
    case automatic
    case compact
    case expanded
}

/// 看板页的列布局。紧凑态一列按页翻，展开态并排两列，宽屏按宽度推导可见列数。
/// 列宽与列数规则两端相同，差别只在分页行为（技术方案 8.2 与 8.4）。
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
    public var coverImage: (CardSummary) -> Image?
    public var mode: BoardColumnsMode
    /// 当前停留的列，用于切换视图时保持位置，以及给页码点提供状态。
    @Binding public var currentColumnID: UUID?

    @Environment(\.horizontalSizeClass) private var sizeClass

    public init(
        columns: [ColumnSummary],
        cards: @escaping (UUID) -> [CardSummary],
        onOpenCard: @escaping (UUID) -> Void,
        onAddCard: @escaping (UUID) -> Void,
        onMoveCard: ((CardDragRequest) -> Void)? = nil,
        onAddColumn: (() -> Void)? = nil,
        onArchiveColumn: ((UUID) -> Void)? = nil,
        coverImage: @escaping (CardSummary) -> Image? = { _ in nil },
        mode: BoardColumnsMode = .automatic,
        currentColumnID: Binding<UUID?> = .constant(nil)
    ) {
        self.columns = columns
        self.cards = cards
        self.onOpenCard = onOpenCard
        self.onAddCard = onAddCard
        self.onMoveCard = onMoveCard
        self.onAddColumn = onAddColumn
        self.onArchiveColumn = onArchiveColumn
        self.coverImage = coverImage
        self.mode = mode
        self._currentColumnID = currentColumnID
    }

    public var body: some View {
        switch resolvedMode {
        case .compact:
            pagedLayout(span: 2)
        case .expanded:
            pagedLayout(span: 1)
        case .automatic:
            adaptiveLayout
        }
    }

    private var resolvedMode: BoardColumnsMode {
        switch mode {
        case .automatic:
            sizeClass == .compact ? .compact : .automatic
        case .compact, .expanded:
            mode
        }
    }

    /// 紧凑态一次显示一列（span 2），展开态一次显示两列（span 1）。
    /// 两者共用一套参数，切换时只改 span，列宽因此连续变化。
    private func pagedLayout(span: Int) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.columnSpacing) {
                ForEach(columns) { column in
                    columnView(column)
                        .containerRelativeFrame(
                            .horizontal,
                            count: 2,
                            span: span,
                            spacing: Metrics.columnSpacing
                        )
                }
                if let onAddColumn {
                    addColumnButton(action: onAddColumn)
                        .containerRelativeFrame(
                            .horizontal,
                            count: 2,
                            span: span,
                            spacing: Metrics.columnSpacing
                        )
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .contentMargins(.horizontal, Metrics.boardHorizontalPadding, for: .scrollContent)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentColumnID)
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
            onArchiveColumn: onArchiveColumn.map { handler in { handler(column.id) } },
            coverImage: coverImage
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
