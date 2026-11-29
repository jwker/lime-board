import LimeBoardCore
import SwiftUI

/// 一列：列头（名称与卡片数）、卡片列表、底部新建入口。
public struct ColumnView: View {
    public var column: ColumnSummary
    public var cards: [CardSummary]
    public var onOpenCard: (UUID) -> Void
    public var onAddCard: (String) -> Void
    public var onRename: ((String) -> Void)?
    /// 拖拽回调。为空时卡片只是普通按钮，不参与拖动。
    public var onDrag: ((CardDragRequest) -> Void)?
    /// 列菜单里的「左移 / 右移」。为空时菜单不显示这两项；到边界时对应项置灰。
    public var onMoveColumn: ((ColumnMoveDirection) -> Void)?
    public var canMoveLeft: Bool
    public var canMoveRight: Bool
    /// 列头是否可以起拖。整列作为容器条目参与排序，起拖区只是列头这一块。
    public var isReorderable: Bool
    /// 是否挂上卡片容器。拖列期间摘掉，免得内层容器挡住列容器的落点。
    public var isCardReorderEnabled: Bool
    /// 卡片封面图。数据库里只存文件名，图片由调用方从本地读出来。
    public var coverImage: (CardSummary) -> Image?
    /// 列菜单里的「归档该列」。为空时菜单不显示这一项。
    public var onArchiveColumn: (() -> Void)?
    /// 列的内容宽度，用于给卡片封面算高度。
    @State private var contentWidth: CGFloat = 0
    // 下面三个高度用来让列高跟着内容走，最多到可视高度。
    @State private var headerHeight: CGFloat = 44
    @State private var cardListHeight: CGFloat = 0
    /// footer 高度是确定值：内联输入比普通按钮高，切��时若靠测量会有一帧算错，
    /// 结果是按钮行盖在输入文字上。
    #if os(iOS)
    private var footerHeight: CGFloat { isAddingCard ? 56 : 40 }
    #else
    private var footerHeight: CGFloat { isAddingCard ? 66 : 40 }
    #endif
    @State private var isAddingCard = false
    @State private var cardDraft = ""
    @State private var isRenaming = false
    @State private var nameDraft = ""

    public init(
        column: ColumnSummary,
        cards: [CardSummary],
        onOpenCard: @escaping (UUID) -> Void,
        onAddCard: @escaping (String) -> Void,
        onRename: ((String) -> Void)? = nil,
        onDrag: ((CardDragRequest) -> Void)? = nil,
        onMoveColumn: ((ColumnMoveDirection) -> Void)? = nil,
        canMoveLeft: Bool = false,
        canMoveRight: Bool = false,
        isReorderable: Bool = false,
        isCardReorderEnabled: Bool = true,
        onArchiveColumn: (() -> Void)? = nil,
        coverImage: @escaping (CardSummary) -> Image? = { _ in nil }
    ) {
        self.column = column
        self.cards = cards
        self.onOpenCard = onOpenCard
        self.onAddCard = onAddCard
        self.onRename = onRename
        self.onDrag = onDrag
        self.onMoveColumn = onMoveColumn
        self.canMoveLeft = canMoveLeft
        self.canMoveRight = canMoveRight
        self.isReorderable = isReorderable
        self.isCardReorderEnabled = isCardReorderEnabled
        self.onArchiveColumn = onArchiveColumn
        self.coverImage = coverImage
    }

    public var body: some View {
        // 列高跟着卡片数量走，最多到可视高度；超出时列内的卡片区滚动。
        GeometryReader { proxy in
            columnBody(available: proxy.size.height)
        }
    }

    private func columnBody(available: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            cardArea(available: available)
        }
        // 只覆盖内容高度，撑满屏幕的是可视高度上限而不是背景。
        .frame(height: columnHeight(available: available), alignment: .top)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width - Metrics.cardPadding * 2
        } action: { width in
            contentWidth = width
        }
        .background(Palette.columnSurface, in: RoundedRectangle(cornerRadius: Metrics.corner))
        // 列有自己的底色，不能继承看板背景给文字指定的深/浅色。
        // 这里必须用 Color.primary，而不是层级样式的 .primary：
        // 后者取的是"当前前景色"的主层级，会跟着看板的白色一起变白。
        .foregroundStyle(Color.primary)
        // 列是一个无障碍容器，UI 测试与 VoiceOver 都按列定位。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("column-\(column.name)")
        .accessibilityLabel(column.name)
    }

    /// 卡片容器只包卡片区与列底部那行。
    ///
    /// 列头必须留在外层：列拖动与卡片拖动是两层容器，起拖区与落点都要分开，
    /// 否则长按列头会被内层当成卡片、落点也只会落到卡片集合里。
    /// 底部那行留在内层，空列（卡片区高度为零）才有地方接住拖进来的卡片。
    @ViewBuilder
    private func cardArea(available: CGFloat) -> some View {
        let area = VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                LazyVStack(spacing: Metrics.cardSpacing) {
                    ForEach(cards) { card in
                        Button {
                            onOpenCard(card.id)
                        } label: {
                            CardFace(
                                card: card,
                                coverImage: coverImage(card),
                                cardWidth: contentWidth > 0 ? contentWidth : nil
                            )
                        }
                        .buttonStyle(.plain)
                        .containerReorderItem(card.id)
                        .accessibilityIdentifier("card-\(card.title)")
                    }
                    .containerReorderable(collectionID: column.id)
                }
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.bottom, Metrics.cardSpacing)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardListHeight = $0 }
            }
            .frame(height: cardAreaHeight(available: available))
            .scrollDisabled(cardListHeight <= cardAreaHeight(available: available))
            footer
        }

        // 拖列期间把卡片容器整个摘掉，而不只是 isEnabled 设为 false：
        // 只关开关时内层仍然占着落点，拖来的列落不到外层容器上。
        if isCardReorderEnabled {
            // 容器级拖拽接线收在 ContainerReorder 一处；这里只把落点翻成卡片语义。
            area.containerReorder(for: CardDragPayload.self, in: column.id, isEnabled: onDrag != nil) { ids in
                ids.map(CardDragPayload.init)
            } onMove: { request in
                onDrag?(CardDragRequest(
                    cardIDs: request.itemIDs,
                    destinationColumnID: request.destinationCollectionID,
                    beforeCardID: request.beforeItemID
                ))
            }
        } else {
            area
        }
    }

    /// 卡片区可用高度：内容少时等于内容高度，内容多时被可视高度截断。
    private func cardAreaHeight(available: CGFloat) -> CGFloat {
        let maxHeight = max(0, available - headerHeight - footerHeight)
        return min(max(0, cardListHeight), maxHeight)
    }

    private func columnHeight(available: CGFloat) -> CGFloat {
        min(available, headerHeight + cardListHeight + footerHeight)
    }

    @ViewBuilder
    private var header: some View {
        if isRenaming {
            InlineNameField(
                text: $nameDraft,
                placeholder: "列名",
                submitTitle: "保存",
                onSubmit: submitRename,
                onCancel: cancelRename
            )
            .padding(.horizontal, Metrics.cardPadding)
            .padding(.vertical, 8)
            .accessibilityIdentifier("rename-column-field")
        } else {
            headerRow
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            headerDragArea
            Menu {
                Button("添加卡片", systemImage: "plus") { isAddingCard = true }
                if onRename != nil {
                    Button("重命名") {
                        nameDraft = column.name
                        isRenaming = true
                    }
                }
                if let onMoveColumn {
                    // 到头了置灰不隐藏：菜单项位置固定，连点几次不用重新找目标。
                    Button("左移", systemImage: "arrow.left") { onMoveColumn(.left) }
                        .disabled(!canMoveLeft)
                    Button("右移", systemImage: "arrow.right") { onMoveColumn(.right) }
                        .disabled(!canMoveRight)
                }
                if let onArchiveColumn {
                    Button("归档该列", systemImage: "archivebox", role: .destructive, action: onArchiveColumn)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            // 只留「⋯」本身：按钮样式不带背景，指示器也藏掉。
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .accessibilityIdentifier("menu-\(column.name)")
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.vertical, 10)
    }

    /// 名称与计数撑满列头剩下的宽度，是列的起拖区。菜单按钮留在外面：
    /// 点按照常打开菜单，长按也不会把整列拖起来。
    @ViewBuilder
    private var headerDragArea: some View {
        let summary = HStack(spacing: 8) {
            Text(column.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .accessibilityIdentifier("column-header-\(column.name)")
            Spacer(minLength: 0)
            Text("\(column.cardCount)")
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
                .monospacedDigit()
                .accessibilityIdentifier("count-\(column.name)")
        }
        .contentShape(Rectangle())
        if isReorderable {
            summary.containerReorderItem(column.id)
        } else {
            summary
        }
    }

    @ViewBuilder
    private var footer: some View {
        if isAddingCard {
            InlineNameField(
                text: $cardDraft,
                placeholder: "卡片标题",
                submitTitle: "添加",
                onSubmit: submitCard,
                onCancel: {
                    cardDraft = ""
                    isAddingCard = false
                }
            )
            .padding(.horizontal, Metrics.cardPadding)
            .padding(.bottom, Metrics.cardSpacing)
            .frame(height: footerHeight)
        } else {
            footerRow
        }
    }

    /// 改名提交。先收起输入框再写库：写库会让父视图重读并重建这一列，
    /// 输入框留着会把草稿和回读到的旧名字混在一起。
    ///
    /// `isRenaming` 在这里也当「已经提交过」的标记用：输入框消失时会失去焦点，
    /// 那个回调会再走一次提交，没有这道闸就会写两遍。
    private func submitRename() {
        guard isRenaming else { return }
        isRenaming = false
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        nameDraft = ""
        guard !name.isEmpty, name != column.name else { return }
        onRename?(name)
    }

    private func cancelRename() {
        isRenaming = false
        nameDraft = ""
    }

    private func submitCard() {
        let title = cardDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        onAddCard(title)
        // 先清空草稿再收起输入框：输入框失去焦点时会回读草稿决定是提交还是取消，
        // 顺序反了会再提交一次。
        cardDraft = ""
    }

    private var footerRow: some View {
        HStack(spacing: 4) {
            Button {
                cardDraft = ""
                isAddingCard = true
            } label: {
                Label("添加卡片", systemImage: "plus")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("start-add-card-\(column.name)")
            Spacer(minLength: 0)
            // 菜单里的「添加卡片」也要能打开内联输入，所以这里保留可见入口。
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.bottom, 4)
    }
}
