import LimeBoardCore
import SwiftUI

/// 卡片详情。iOS 以全屏弹出、macOS 以面板弹出，内容一致。
public struct CardDetailView: View {
    @Bindable private var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss
    /// 由调用方提供选图能力（iOS 相册、macOS 文件）。
    /// 调用方负责把图片落盘，回来后用 `onCoverStored` 把文件名交给模型。
    private let pickCover: () -> Void
    /// 远端变化计数。变化时保留草稿地重读。
    private let refreshToken: Int

    public init(model: CardDetailModel, refreshToken: Int = 0, pickCover: @escaping () -> Void) {
        self.model = model
        self.refreshToken = refreshToken
        self.pickCover = pickCover
    }

    public var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            SheetTopBar(title: model.detail?.title ?? "卡片") {
                SheetCircleButton(systemImage: "xmark", title: "关闭") { close() }
                moreMenu
            }
            Divider()
            content
        }
        #else
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        EditButton()
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(title: "完成") { close() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        moreMenu
                    }
                }
        }
        #endif
    }

    /// 列表与浮层。两端一致。
    private var content: some View {
        List {
            coverSection
            titleSection
            locationSection
            labelsSection
            checklistsSection
            dueDateSection
            notesSection
            commentsSection
            // 给悬浮的评论输入条留出可滚动的空白。
            Color.clear
                .frame(height: 56)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // 评论输入条：试过系统的 .bottomBar，在全屏弹窗里不预留空间、
        // 输入框被压成小胶囊，观感比自绘差，所以两端都用 safeAreaInset，
        // 但输入框用官方的 roundedBorder 样式，不自己画边框。
        .overlay(alignment: .bottom) { commentBar }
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
        // 下拉关闭、侧滑关闭也要把草稿写回。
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
        // 同 titleSection：多行 TextField 在 macOS 的 List 里收不到输入。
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

    /// 底部评论输入条。通栏玻璃，用较高的白色 tint 压住列表内容，
    /// 只保留玻璃的折光和边缘；纯玻璃在这个浅色密集列表上会显得脏。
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

    // MARK: - 各区块

    @ViewBuilder
    private var coverSection: some View {
        if model.detail?.coverImageName != nil {
            Section {
                if let image = model.coverImage {
                    image.resizable().scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 180)
                        .clipped()
                }
                HStack {
                    Menu("更换封面") {
                        Button("宽版（16:9）") { model.setCoverAspect(.wide) }
                        Button("方形（1:1）") { model.setCoverAspect(.square) }
                        Divider()
                        Button("从图片重新选择") { pickCover() }
                        Button("移除封面", role: .destructive) { model.removeCover() }
                    }
                    .font(.footnote)
                    .accessibilityIdentifier("cover-menu")
                    Spacer()
                    Text(model.detail?.coverAspect == .square ? "方形" : "宽版")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
        } else {
            Section {
                Button {
                    pickCover()
                } label: {
                    Label("设置封面", systemImage: "photo")
                }
                .accessibilityIdentifier("set-cover")
            }
        }
    }

    private var titleSection: some View {
        Section {
            // macOS 上 `axis: .vertical` 的 TextField 在 List 里收不到键盘输入（实测），
            // 单行输入框正常，所以标题按平台分开。
            #if os(macOS)
            TextField("标题", text: $model.titleDraft)
                .font(.headline)
                .onSubmit { model.commitTitle() }
                .accessibilityIdentifier("card-title-field")
            #else
            TextField("标题", text: $model.titleDraft, axis: .vertical)
                .font(.headline)
                .onSubmit { model.commitTitle() }
                .accessibilityIdentifier("card-title-field")
            #endif
        }
    }

    private var locationSection: some View {
        Section {
            // LabeledContent 负责「标签 / 内容」两列对齐与动态字体换行。
            LabeledContent("看板") {
                Text(model.detail?.boardName ?? "")
            }
            LabeledContent("列") {
                Text(model.detail?.columnName ?? "")
            }
            LabeledContent("移动") {
                Menu("选择目标列") {
                    ForEach(model.columns) { column in
                        Button(column.name) { model.move(to: column.id) }
                    }
                }
                .accessibilityIdentifier("move-menu")
            }
        }
    }

    @ViewBuilder
    private var labelsSection: some View {
        Section("标签") {
            let selected = Set((model.detail?.labels ?? []).map(\.id))
            if model.boardLabels.isEmpty {
                Text("这块看板还没有标签").font(.footnote).foregroundStyle(.secondary)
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
                                .background(Color(hex: label.colorHex).opacity(selected.contains(label.id) ? 1 : 0.25))
                                .foregroundStyle(selected.contains(label.id) ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("label-\(label.name)")
                    }
                }
                .padding(.vertical, 2)
            }

            HStack {
                TextField("新建标签", text: $model.newLabelName)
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
    private var checklistsSection: some View {
        ForEach(model.detail?.checklists ?? []) { checklist in
            Section {
                ForEach(checklist.items) { item in
                    HStack {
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

                HStack {
                    TextField("添加条目", text: Binding(
                        get: { model.itemDrafts[checklist.id] ?? "" },
                        set: { model.itemDrafts[checklist.id] = $0 }
                    ))
                    .onSubmit { model.addItem(to: checklist.id) }
                    Button("加入") { model.addItem(to: checklist.id) }
                        .font(.footnote)
                }
            } header: {
                HStack {
                    Text("\(checklist.title) \(checklist.done)/\(checklist.items.count)")
                    Spacer()
                    Button {
                        model.deleteChecklist(checklist.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }

        Section {
            Button {
                model.addChecklist()
            } label: {
                Label("添加清单", systemImage: "checklist")
            }
            .accessibilityIdentifier("add-checklist")
        }
    }

    @ViewBuilder
    private var dueDateSection: some View {
        Section("到期日") {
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
                }
            }
        }
    }

    private var notesSection: some View {
        Section("描述") {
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

    private var commentsSection: some View {
        Section("评论") {
            ForEach(model.detail?.comments ?? []) { comment in
                VStack(alignment: .leading, spacing: 2) {
                    Text(comment.body)
                    HStack(spacing: 6) {
                        Text(CardDateFormat.relative(comment.createdAt))
                        if comment.isEdited { Text("已编辑") }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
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

/// 简单的流式布局，用于标签色块换行。
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rows: CGFloat = 1
        var x: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                rows += 1
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: rows * rowHeight + (rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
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
