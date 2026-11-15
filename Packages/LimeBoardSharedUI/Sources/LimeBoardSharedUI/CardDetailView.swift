import LimeBoardCore
import SwiftUI

/// 卡片详情。
///
/// 骨架：顶部是卡片的正面（封面、标签色条、标题、元信息行），下面是分区内容，
/// 每个分区是一张卡片。两端共用同一套骨架：iOS 是导航栈里的一页，
/// macOS 是弹出面板。
public struct CardDetailView: View {
    @Bindable private var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss
    /// 由调用方提供选图能力（iOS 相册、macOS 文件）。
    /// 调用方负责把图片落盘，回来后用 `onCoverStored` 把文件名交给模型。
    private let pickCover: () -> Void
    /// 远端变化计数。变化时保留草稿地重读。
    private let refreshToken: Int
    /// 封面放大预览是否打开。
    @State private var isPreviewingCover = false
    /// 预览里的缩放倍数与位移。
    @State private var previewScale: CGFloat = 1
    @State private var previewOffset: CGSize = .zero
    /// 详情页里封面的最大高度。图片按原始比例缩放，超出这个高度就留白。
    private let coverMaxHeight: CGFloat = 360

    public init(model: CardDetailModel, refreshToken: Int = 0, pickCover: @escaping () -> Void) {
        self.model = model
        self.refreshToken = refreshToken
        self.pickCover = pickCover
    }

    public var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            SheetTopBar(title: model.detail?.boardName ?? "卡片") {
                SheetCircleButton(systemImage: "xmark", title: "关闭") { close() }
                moreMenu
            }
            Divider()
            page
        }
        .overlay { coverPreview }
        #else
        page
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(model.detail?.boardName ?? "")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    moreMenu
                }
            }
            .overlay { coverPreview }
        #endif
    }

    /// 页面本体。用 `List` 但把它当滚动容器：行背景透明、行分隔线隐藏，
    /// 每一行自己画出分区卡片的样式。这样清单条目的拖动排序仍然可用。
    private var page: some View {
        VStack(spacing: 0) {
            content
            // 评论输入条固定在底部。
            commentBar
        }
    }

    /// 可滚动的部分。
    private var content: some View {
        List {
            cardFaceRow
            locationRow
            labelsRow
            checklistsRows
            dueDateRow
            notesRow
            commentsRows
        }
        .listStyle(.plain)
        // 行间距走下边距：listRowSpacing 只有 iOS 有。
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 18, trailing: 20))
        .listRowBackground(Color.clear)
        #if os(iOS)
        .scrollContentBackground(.hidden)
        #endif
        .background(pageBackground)
        .overlay {
            // 另一端把这张卡归档了，本机读到的是已归档的记录，也一样盖上提示。
            if model.detail == nil || model.isArchived {
                EmptyStateView(
                    title: "卡片已归档",
                    message: "这张卡片已在其他设备或本机被归档，不能继续编辑。",
                    actionTitle: "完成"
                ) {
                    dismiss()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.regularMaterial)
            }
        }
        .onChange(of: refreshToken) { model.reloadPreservingDrafts() }
        // 离开页面时把草稿写回。
        .onDisappear {
            model.commitTitle()
            model.commitNotes()
        }
        .alert("编辑评论", isPresented: Binding(
            get: { model.editingCommentID != nil },
            set: { if !$0 { model.cancelEditingComment() } }
        )) {
            #if os(macOS)
            TextField("评论", text: $model.editingCommentBody)
            #else
            TextField("评论", text: $model.editingCommentBody, axis: .vertical)
            #endif
            Button("保存") { model.commitEditingComment() }
            Button("取消", role: .cancel) { model.cancelEditingComment() }
        }
    }

    /// 页面底板：两端都用系统的窗口底色，不跟看板背景走。
    private var pageBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(.systemBackground)
        #endif
    }

    // MARK: - 卡片正面

    /// 顶部那张卡：跟列里看到的是同一张脸，只是标题可以改。
    private var cardFaceRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverArea
            VStack(alignment: .leading, spacing: 8) {
                if !labelColors.isEmpty {
                    LabelBars(colors: labelColors)
                }
                titleField
                metaRow
            }
            .padding(Metrics.cardPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardSurfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
        .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
        .listRowSeparator(.hidden)
    }

    /// 封面。有图就把菜单按钮压在右上角；没图给一块占位，点一下去选图。
    @ViewBuilder
    private var coverArea: some View {
        if let image = model.coverImage {
            ZStack(alignment: .topTrailing) {
                // 详情页显示完整图片：等比缩放放进有限高的框里，四周留白。
                // 宽版与方形只作用在列表里的卡片正面，这里不裁剪。
                image.resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: coverMaxHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { isPreviewingCover = true }
                    .accessibilityLabel("封面图片")
                    .accessibilityHint("点按放大预览")
                    .accessibilityIdentifier("cover-image")
                coverMenu
                    .padding(8)
            }
        } else {
            Button {
                pickCover()
            } label: {
                Label("设置封面", systemImage: "photo")
                    .font(.callout)
                    .frame(maxWidth: .infinity)
                    .frame(height: 110)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Metrics.corner))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("set-cover")
        }
    }

    /// 封面的菜单：换比例、重新选图、移除。
    private var coverMenu: some View {
        Menu {
            Button("宽版（16:9）") { model.setCoverAspect(.wide) }
            Button("方形（1:1）") { model.setCoverAspect(.square) }
            Divider()
            Button("从图片重新选择") { pickCover() }
            Button("移除封面", role: .destructive) { model.removeCover() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.ultraThinMaterial))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("封面选项")
        .accessibilityIdentifier("cover-menu")
    }

    private var labelColors: [String] {
        (model.detail?.labels ?? []).map(\.colorHex)
    }

    /// 标题：点一下就能改。
    private var titleField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if model.detail?.isCompleted == true {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.completion)
            }
            // macOS 上多行 TextField 在 List 里收不到键盘输入（实测），
            // 单行输入框正常，所以标题按平台分开。
            #if os(macOS)
            TextField("标题", text: $model.titleDraft)
                .font(.title3.weight(.semibold))
                .onSubmit { model.commitTitle() }
                .accessibilityIdentifier("card-title-field")
            #else
            TextField("标题", text: $model.titleDraft, axis: .vertical)
                .font(.title3.weight(.semibold))
                .onSubmit { model.commitTitle() }
                .accessibilityIdentifier("card-title-field")
            #endif
        }
    }

    /// 卡片正面的元信息行：到期日、清单进度、评论数。
    private var metaRow: some View {
        HStack(spacing: 10) {
            if let due = model.detail?.dueDate {
                Label(CardDateFormat.pill(due), systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            if checklistTotal > 0 {
                Label("\(checklistDone)/\(checklistTotal)", systemImage: "checklist")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            if let comments = model.detail?.comments, !comments.isEmpty {
                Label("\(comments.count)", systemImage: "bubble.left")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    private var checklistTotal: Int {
        (model.detail?.checklists ?? []).reduce(0) { $0 + $1.items.count }
    }

    private var checklistDone: Int {
        (model.detail?.checklists ?? []).reduce(0) { $0 + $1.items.filter(\.isCompleted).count }
    }

    // MARK: - 分区

    /// 一个分区：标题在上，卡片在下。
    private func sectionCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(sectionSurface, in: RoundedRectangle(cornerRadius: Metrics.corner))
        }
        .listRowSeparator(.hidden)
    }

    private var sectionSurface: Color {
        Color.primary.opacity(0.05)
    }

    /// 位置：看板与列写在一行，「移动」是行末的菜单。
    private var locationRow: some View {
        sectionCard("位置") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.detail?.boardName ?? "")
                        .font(.callout.weight(.medium))
                    Text(model.detail?.columnName ?? "")
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
                Menu {
                    ForEach(model.columns) { column in
                        Button(column.name) { model.move(to: column.id) }
                    }
                } label: {
                    Label("移动", systemImage: "arrow.right.circle")
                        .font(.callout)
                }
                .accessibilityIdentifier("move-menu")
            }
        }
    }

    private var labelsRow: some View {
        sectionCard("标签") {
            let selected = Set((model.detail?.labels ?? []).map(\.id))
            if model.boardLabels.isEmpty {
                Text("这块看板还没有标签")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                FlowRow(spacing: 6) {
                    ForEach(model.boardLabels) { label in
                        Button {
                            model.toggle(label.id)
                        } label: {
                            Text(label.name.isEmpty ? "  " : label.name)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(Color(hex: label.colorHex).opacity(selected.contains(label.id) ? 1 : 0.25))
                                )
                                .foregroundStyle(selected.contains(label.id) ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("label-\(label.name)")
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("新建标签", text: $model.newLabelName)
                    .textFieldStyle(.roundedBorder)
                ColorPicker("", selection: Binding(
                    get: { Color(hex: model.newLabelColor) },
                    set: { model.newLabelColor = $0.hexString }
                ))
                .labelsHidden()
                Button("添加") { model.createAndAttachLabel() }
                    .disabled(model.newLabelName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .font(.footnote)
        }
    }

    @ViewBuilder
    private var checklistsRows: some View {
        ForEach(model.detail?.checklists ?? []) { checklist in
            sectionCard("\(checklist.title)  \(checklist.done)/\(checklist.items.count)") {
                ForEach(checklist.items) { item in
                    HStack(spacing: 10) {
                        Button {
                            model.toggleItem(item.id)
                        } label: {
                            Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                                .foregroundStyle(item.isCompleted ? Palette.completion : .secondary)
                        }
                        .buttonStyle(.plain)
                        Text(item.text)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        Spacer()
                        Button {
                            model.deleteItem(item.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .onMove { source, destination in
                    model.moveItems(in: checklist.id, from: source, to: destination)
                }

                HStack(spacing: 8) {
                    TextField("添加条目", text: Binding(
                        get: { model.itemDrafts[checklist.id] ?? "" },
                        set: { model.itemDrafts[checklist.id] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.addItem(to: checklist.id) }
                    Button("加入") { model.addItem(to: checklist.id) }
                        .font(.footnote)
                }
            }
        }

        sectionCard("") {
            Button {
                model.addChecklist()
            } label: {
                Label("添加清单", systemImage: "checklist")
                    .font(.callout)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("add-checklist")
        }
    }

    private var dueDateRow: some View {
        sectionCard("到期日") {
            if let due = model.detail?.dueDate {
                DatePicker("日期", selection: Binding(
                    get: { due },
                    set: { model.setDueDate($0) }
                ), displayedComponents: .date)
                Button("清除到期日", role: .destructive) { model.setDueDate(nil) }
                    .font(.footnote)
            } else {
                Button {
                    model.setDueDate(Calendar.current.startOfDay(for: .now))
                } label: {
                    Label("设置到期日", systemImage: "calendar")
                        .font(.callout)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var notesRow: some View {
        sectionCard("描述") {
            #if os(macOS)
            TextEditor(text: $model.notesDraft)
                .frame(minHeight: 90)
                .accessibilityIdentifier("card-notes-field")
            #else
            TextField("添加描述", text: $model.notesDraft, axis: .vertical)
                .lineLimit(3...8)
                .onSubmit { model.commitNotes() }
                .accessibilityIdentifier("card-notes-field")
            #endif
        }
    }

    private var commentsRows: some View {
        sectionCard("评论") {
            if (model.detail?.comments ?? []).isEmpty {
                Text("还没有评论")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                ForEach(model.detail?.comments ?? []) { comment in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(comment.body)
                            .font(.callout)
                        HStack(spacing: 6) {
                            Text(CardDateFormat.relative(comment.createdAt))
                            if comment.isEdited { Text("已编辑") }
                        }
                        .font(.caption2)
                        .foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .swipeActions {
                        Button("编辑") { model.beginEditingComment(comment) }
                        Button("删除", role: .destructive) { model.deleteComment(comment.id) }
                    }
                    .contextMenu {
                        Button("编辑") { model.beginEditingComment(comment) }
                        Button("删除", role: .destructive) { model.deleteComment(comment.id) }
                    }
                }
            }
        }
    }

    /// 封面预览：整页盖住，图片按原始比例放到最大，点任意处关闭。
    ///
    /// 用原图而不是缩略图：缩略图最长边 600，放大看是糊的。
    @ViewBuilder
    private var coverPreview: some View {
        if isPreviewingCover, let image = model.coverOriginalImage ?? model.coverImage {
            ZStack {
                Color.black.opacity(0.92)
                    .ignoresSafeArea()
                image.resizable()
                    .scaledToFit()
                    .padding(28)
                    .scaleEffect(previewScale)
                    .offset(previewOffset)
                    .gesture(previewGesture)
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            closePreview()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(.white.opacity(0.18)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭预览")
                        .accessibilityIdentifier("cover-preview-close")
                    }
                    Spacer()
                }
                .padding(16)
            }
            .contentShape(Rectangle())
            .onTapGesture { closePreview() }
            .accessibilityIdentifier("cover-preview")
        }
    }

    /// 预览的手势：双指缩放，放大后可以拖动。
    private var previewGesture: some Gesture {
        SimultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    previewScale = min(max(value.magnification, 1), 4)
                }
                .onEnded { _ in
                    if previewScale <= 1 { previewOffset = .zero }
                },
            DragGesture()
                .onChanged { value in
                    guard previewScale > 1 else { return }
                    previewOffset = value.translation
                }
                .onEnded { _ in
                    if previewScale <= 1 { previewOffset = .zero }
                }
        )
    }

    private func closePreview() {
        isPreviewingCover = false
        previewScale = 1
        previewOffset = .zero
    }

    // MARK: - 菜单与输入

    /// 更多操作的菜单。macOS 上是顶栏里的圆形按钮，iOS 上是导航栏的菜单。
    private var moreMenu: some View {
        Menu {
            Button(model.detail?.isCompleted == true ? "标记未完成" : "标记完成",
                   systemImage: "checkmark.circle") {
                model.toggleCompleted()
            }
            Button("归档卡片", systemImage: "archivebox", role: .destructive) {
                model.archive()
                dismiss()
            }
        } label: {
            #if os(macOS)
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.quaternary))
            #else
            Image(systemName: "ellipsis.circle")
            #endif
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("更多")
        .accessibilityIdentifier("card-menu")
    }

    /// 关闭详情：先把草稿写回去。
    private func close() {
        model.commitTitle()
        model.commitNotes()
        dismiss()
    }

    /// 只负责输入框本身，底部容器由平台各自决定。
    private var commentField: some View {
        #if os(macOS)
        TextField("写评论", text: $model.newComment)
            .textFieldStyle(.plain)
            .onSubmit { model.addComment() }
            .accessibilityIdentifier("comment-field")
        #else
        TextField("写评论", text: $model.newComment, axis: .vertical)
            .lineLimit(1...4)
            .textFieldStyle(.plain)
            .onSubmit { model.addComment() }
            .accessibilityIdentifier("comment-field")
        #endif
    }

    /// 底部评论输入条。通栏玻璃，只保留折光和边缘。
    private var commentBar: some View {
        HStack(spacing: 8) {
            commentField
                .textFieldStyle(.plain)
            Button("发送") { model.addComment() }
                .font(.footnote.weight(.medium))
                .disabled(model.newComment.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("发送评论")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(Color.white.opacity(0.6)), in: Rectangle())
    }
}

/// 简单的流式布局，用于标签色块换行。
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                totalWidth = max(totalWidth, rowWidth)
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        totalWidth = max(totalWidth, rowWidth)
        return CGSize(width: totalWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

extension Color {
    /// 取 sRGB 分量拼成十六进制，供仓储存储。
    var hexString: String {
        #if canImport(UIKit)
        let resolved = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "#4E8FD6" }
        #else
        let resolved = NSColor(self).usingColorSpace(.sRGB) ?? .systemBlue
        let r = resolved.redComponent, g = resolved.greenComponent, b = resolved.blueComponent
        #endif
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
