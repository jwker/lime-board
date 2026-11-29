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

/// 一次列拖拽：把哪些列插到哪一列之前。`beforeColumnID` 为空表示看板末尾。
public struct ColumnDragRequest: Hashable, Sendable {
    public var columnIDs: [UUID]
    public var beforeColumnID: UUID?

    public init(columnIDs: [UUID], beforeColumnID: UUID?) {
        self.columnIDs = columnIDs
        self.beforeColumnID = beforeColumnID
    }
}

/// 列菜单里一次挪一格的方向。目标下标由看板页按当前列快照算出，界面不传下标。
public enum ColumnMoveDirection: Sendable {
    case left
    case right
}

/// 列布局的三种取值。
/// `automatic` 按尺寸类决定（iPhone 紧凑态、iPad 按宽度推导），
/// `compact` 与 `expanded` 是 iPhone 上用户手动切换的两种视图。
public enum BoardColumnsMode: String, Sendable, CaseIterable {
    case automatic
    case compact
    case expanded
}

/// 看板页的列布局。紧凑态一列按页翻，展开态并排两列，宽屏按宽度推导可见列数。
/// 列宽与列数规则两端相同，差别只在分页行为（技术方案 8.2 与 8.4）。
public struct BoardColumnsView: View {
    /// 这些列属于哪个看板。列的拖拽排序把看板当作外层集合的标识。
    public var boardID: UUID
    public var columns: [ColumnSummary]
    public var cards: (UUID) -> [CardSummary]
    public var onOpenCard: (UUID) -> Void
    public var onAddCard: (UUID, String) -> Void
    public var onAddColumn: ((String) -> Void)?
    public var onRenameColumn: ((UUID, String) -> Void)?
    public var onMoveCard: ((CardDragRequest) -> Void)?
    /// 列菜单里「左移 / 右移」的动作，参数是列的 id 与方向。为空时菜单不显示这两项。
    public var onMoveColumn: ((UUID, ColumnMoveDirection) -> Void)?
    /// 拖动列头排序的动作。为空时不启用列的拖动，列头只是普通内容。
    public var onMoveColumnDrag: ((ColumnDragRequest) -> Void)?
    /// 列拖动开始与结束的回调，参数是「是否正在拖」与被拖的列 id。
    public var onColumnDragStateChange: ((_ isDragging: Bool, _ columnID: UUID?) -> Void)?
    /// 列拖动进行中：卡片容器收起，让列容器接管整个列的落点。
    public var isColumnDragging: Bool
    /// 列菜单里「归档该列」的动作，参数是列的 id。为空时菜单不显示这一项。
    public var onArchiveColumn: ((UUID) -> Void)?
    /// 内联输入被取消时回调。空看板用它把「还没有列」的空状态放回来。
    public var onAddColumnCancelled: (() -> Void)?
    public var coverImage: (CardSummary) -> Image?
    public var mode: BoardColumnsMode
    /// 当前停留的列，用于切换视图时保持位置，以及给页码点提供状态。
    @Binding public var currentColumnID: UUID?
    /// 由外部（看板菜单）触发新建列：递增这个值就会打开末尾的内联输入。
    public var addColumnRequest: Int
    @State private var isAddingColumn = false
    @State private var columnDraft = ""
    /// 已经处理过的请求数。挂载时也可能带着待处理的请求，所以要记住上次处理到哪。
    @State private var handledAddRequest = 0

    @Environment(\.horizontalSizeClass) private var sizeClass

    public init(
        boardID: UUID,
        columns: [ColumnSummary],
        cards: @escaping (UUID) -> [CardSummary],
        onOpenCard: @escaping (UUID) -> Void,
        onAddCard: @escaping (UUID, String) -> Void,
        onMoveCard: ((CardDragRequest) -> Void)? = nil,
        onMoveColumn: ((UUID, ColumnMoveDirection) -> Void)? = nil,
        onMoveColumnDrag: ((ColumnDragRequest) -> Void)? = nil,
        onColumnDragStateChange: ((_ isDragging: Bool, _ columnID: UUID?) -> Void)? = nil,
        isColumnDragging: Bool = false,
        onAddColumn: ((String) -> Void)? = nil,
        onRenameColumn: ((UUID, String) -> Void)? = nil,
        onArchiveColumn: ((UUID) -> Void)? = nil,
        onAddColumnCancelled: (() -> Void)? = nil,
        coverImage: @escaping (CardSummary) -> Image? = { _ in nil },
        mode: BoardColumnsMode = .automatic,
        currentColumnID: Binding<UUID?> = .constant(nil),
        addColumnRequest: Int = 0
    ) {
        self.boardID = boardID
        self.columns = columns
        self.cards = cards
        self.onOpenCard = onOpenCard
        self.onAddCard = onAddCard
        self.onAddColumn = onAddColumn
        self.onRenameColumn = onRenameColumn
        self.onMoveCard = onMoveCard
        self.onMoveColumn = onMoveColumn
        self.onMoveColumnDrag = onMoveColumnDrag
        self.onColumnDragStateChange = onColumnDragStateChange
        self.isColumnDragging = isColumnDragging
        self.onArchiveColumn = onArchiveColumn
        self.onAddColumnCancelled = onAddColumnCancelled
        self.coverImage = coverImage
        self.mode = mode
        self._currentColumnID = currentColumnID
        self.addColumnRequest = addColumnRequest
    }

    public var body: some View {
        ScrollViewReader { proxy in
            columnReorderContainer(content)
                .onAppear { openAddColumn(proxy: proxy) }
                .onChange(of: addColumnRequest) { _, _ in openAddColumn(proxy: proxy) }
                .onChange(of: isAddingColumn) { _, adding in
                    guard adding else { return }
                    withAnimation(.snappy(duration: 0.25)) {
                        proxy.scrollTo(Self.addColumnAnchor, anchor: .trailing)
                    }
                }
        }
    }

    /// 打开末尾的内联输入并滚到可见位置。
    ///
    /// 刚挂载时也可能带着待处理的请求：空看板点「新建列」时，看板页会先把这一列
    /// 视图挂上来，内联输入才有地方出现。所以除了请求变化，挂载时也要看一眼。
    private func openAddColumn(proxy: ScrollViewProxy) {
        guard addColumnRequest > handledAddRequest else { return }
        handledAddRequest = addColumnRequest
        columnDraft = ""
        isAddingColumn = true
        withAnimation(.snappy(duration: 0.25)) {
            proxy.scrollTo(Self.addColumnAnchor, anchor: .trailing)
        }
    }

    private static let addColumnAnchor = "add-column-anchor"

    @ViewBuilder
    private var content: some View {
        switch resolvedMode {
        case .compact:
            pagedLayout(mode: .compact)
        case .expanded:
            pagedLayout(mode: .expanded)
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

    /// 紧凑态一屏一列并居中；展开态第一列完整、第二列露出大半。
    private func pagedLayout(mode: BoardColumnsMode) -> some View {
        GeometryReader { proxy in
            let screen = proxy.size.width
            let available = max(0, screen - Metrics.boardHorizontalPadding * 2)

            if mode == .compact {
                compactPaging(pageWidth: screen)
            } else {
                expandedPaging(columnWidth: available * Metrics.expandedColumnFraction)
            }
        }
    }

    /// 紧凑态一页正好一屏，列在页内留边。页宽相同，翻页偏移就是屏宽的整数倍，不会错位。
    /// 没有换成 TabView(.page)：它会把不可见页从无障碍树里移除，跨列的容器拖拽也无法工作，
    /// 而且「添加列」那页会多出一个页码点。
    private func compactPaging(pageWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(columns) { column in
                    columnView(column)
                        .padding(.horizontal, Metrics.boardHorizontalPadding)
                        .frame(width: pageWidth)
                }
                .containerReorderable(collectionID: boardID)
                if onAddColumn != nil {
                    addColumnPlaceholder(width: pageWidth)
                        .padding(.horizontal, Metrics.boardHorizontalPadding)
                        .frame(width: pageWidth)
                        .id(Self.addColumnAnchor)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentColumnID)
        .scrollIndicators(.hidden)
    }

    /// 展开态：列宽小于一屏，第二列露出一部分，按列对齐而不是整页翻。
    private func expandedPaging(columnWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.columnSpacing) {
                ForEach(columns) { column in
                    columnView(column)
                        .frame(width: columnWidth)
                }
                .containerReorderable(collectionID: boardID)
                if onAddColumn != nil {
                    addColumnPlaceholder(width: columnWidth)
                        .frame(width: columnWidth)
                        .id(Self.addColumnAnchor)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .contentMargins(.horizontal, Metrics.boardHorizontalPadding, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $currentColumnID)
        .scrollIndicators(.hidden)
    }

    /// 宽屏（iPad）：列宽固定，窗口变宽时显示更多列，超出部分横向滚动。
    private var adaptiveLayout: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.columnSpacing) {
                ForEach(columns) { column in
                    columnView(column)
                        .frame(width: Metrics.columnWidth)
                }
                .containerReorderable(collectionID: boardID)
                if onAddColumn != nil {
                    addColumnPlaceholder(width: Metrics.columnWidth)
                        .frame(width: Metrics.columnWidth)
                        .id(Self.addColumnAnchor)
                }
            }
            .padding(.vertical, 8)
        }
        .contentMargins(.horizontal, Metrics.boardHorizontalPadding, for: .scrollContent)
    }

    /// 列的拖拽容器：整个列区域都是落点，落在哪里都按「插到某一列之前」或「末尾」算。
    /// 没有拖动回调时不挂，列头也就不起拖。
    @ViewBuilder
    private func columnReorderContainer(_ content: some View) -> some View {
        if let onMoveColumnDrag {
            content.containerReorder(for: ColumnDragPayload.self, in: boardID) { ids in
                ids.map(ColumnDragPayload.init)
            } onMove: { request in
                onMoveColumnDrag(ColumnDragRequest(
                    columnIDs: request.itemIDs,
                    beforeColumnID: request.beforeItemID
                ))
            } onDragStateChange: { isDragging, itemIDs in
                // 内层卡片拖动也会冒泡到这里；按列 id 过滤，只有拖列才通知。
                let columnID = itemIDs.first { id in columns.contains { $0.id == id } }
                onColumnDragStateChange?(isDragging, columnID)
            }
        } else {
            content
        }
    }

    private func columnView(_ column: ColumnSummary) -> some View {
        let index = columns.firstIndex { $0.id == column.id } ?? 0
        return ColumnView(
            column: column,
            cards: cards(column.id),
            onOpenCard: onOpenCard,
            onAddCard: { title in onAddCard(column.id, title) },
            onRename: onRenameColumn.map { handler in { name in handler(column.id, name) } },
            onDrag: onMoveCard,
            onMoveColumn: onMoveColumn.map { handler in { direction in handler(column.id, direction) } },
            canMoveLeft: index > 0,
            canMoveRight: index < columns.count - 1,
            isReorderable: onMoveColumnDrag != nil,
            isCardReorderEnabled: !isColumnDragging,
            onArchiveColumn: onArchiveColumn.map { handler in { handler(column.id) } },
            coverImage: coverImage
        )
    }

    /// 「添加另一个列表」：半透明白底压在看板背景上，文字沿用看板前景色。
    @ViewBuilder
    private func addColumnPlaceholder(width: CGFloat) -> some View {
        if isAddingColumn {
            InlineNameField(
                text: $columnDraft,
                placeholder: "列名",
                submitTitle: "添加",
                onSubmit: submitColumn,
                onCancel: {
                    columnDraft = ""
                    isAddingColumn = false
                    onAddColumnCancelled?()
                }
            )
            .padding(.vertical, Metrics.cardSpacing)
            #if os(iOS)
            .frame(height: 60)
            #else
            .frame(height: 66)
            #endif
        } else {
            Button {
                columnDraft = ""
                isAddingColumn = true
            } label: {
                Label("添加另一个列表", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.cardPadding)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            .background(Palette.addColumnSurface, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .accessibilityIdentifier("start-add-column")
        }
    }

    private func submitColumn() {
        let name = columnDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        onAddColumn?(name)
        // 先清空草稿再收起输入框：输入框失去焦点时会回读草稿决定是提交还是取消，
        // 顺序反了会再提交一次。
        columnDraft = ""
    }

}

extension CardDragRequest {
    /// 把一次拖拽落到数据层。多选拖动时按顺序逐张移动，
    /// 每张都重新算一次目标位置，保证顺序与界面里看到的一致。
    ///
    /// 返回第一张卡片的移动结果：界面用它登记撤销，把卡片放回原列原位置。
    @discardableResult
    @MainActor
    public func apply(to repository: SwiftDataBoardRepository) throws -> CardMove? {
        var firstMove: CardMove?
        for cardID in cardIDs {
            let destination = try repository.cards(inColumn: destinationColumnID)
            let index = beforeCardID.flatMap { before in
                destination.firstIndex { $0.id == before }
            } ?? destination.count
            // 落下时容器的排序回调与落点回调可能各来一次，
            // 目标位置与当前位置相同时直接跳过，避免写两遍库、重建两遍视图。
            if let current = destination.firstIndex(where: { $0.id == cardID }), current == index {
                continue
            }
            let move = try repository.moveCard(cardID, to: destinationColumnID, at: index)
            if firstMove == nil { firstMove = move }
        }
        return firstMove
    }
}

/// 空状态。底层直接用系统的 `ContentUnavailableView`，排版、无障碍与
/// 动态字体交给系统；这里只是把「标题 + 说明 + 可选按钮」的调用方式固定下来。
public struct EmptyStateView: View {
    public var title: String
    public var message: String
    public var actionTitle: String?
    public var action: (() -> Void)?
    /// 图标，默认用系统给空状态配的占位图标。
    public var systemImage: String

    public init(
        title: String,
        message: String,
        actionTitle: String? = nil,
        systemImage: String = "square.grid.2x2",
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.systemImage = systemImage
        self.action = action
    }

    public var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
