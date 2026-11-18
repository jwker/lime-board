import LimeBoardCore
import SwiftUI

/// 卡片详情。
///
/// 骨架：顶部是卡片的正面（封面、标签色条、标题、元信息行），下面是分区内容。
///
/// 分区不用一张张卡片：整页浅灰底，内容区块是白的，区块之间一条细线。
/// 卡片正面是唯一保留卡片感的一块（封面加白底卡身）。
public struct CardDetailView: View {
    @Bindable private var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss
    /// 由调用方提供选图能力（iOS 相册）。
    /// 调用方负责把图片落盘，回来后用 `onCoverStored` 把文件名交给模型。
    private let pickCover: () -> Void
    /// 远端变化计数。变化时保留草稿地重读。
    private let refreshToken: Int
    /// 封面放大预览是否打开。
    @State private var isPreviewingCover = false
    /// 预览里的缩放倍数与位移。
    @State private var previewScale: CGFloat = 1
    @State private var previewOffset: CGSize = .zero
    /// 封面比例。与列表里的卡片正面同一套规则：宽版 9:16，方形 1:1。
    private var coverRatio: CGFloat {
        model.detail?.coverAspect == .square ? 1 : 9.0 / 16.0
    }
    /// 封面宽度。用来按比例算高度。
    ///
    /// 不能用 `aspectRatio` 直接算：List 行的高度提案是无限的，
    /// 它会把封面撑到整行那么高（实测整屏都是那张图）。
    @State private var coverWidth: CGFloat = 0
    /// 描述的编辑器弹窗是否打开。
    @State private var editingNotes = false
    /// 打开描述编辑器时的快照。取消时用它把草稿恢复回去。
    @State private var notesSnapshot = ""
    /// 这次编辑是否已经提交。提交过就不能再恢复快照：
    /// 恢复会把刚写进去的新值改回旧值。
    @State private var notesCommitted = false
    /// 正在编辑哪条评论。`nil` 表示不编辑。
    @State private var editingComment: CommentTarget?
    /// 评论的编辑器弹窗是否打开。
    @State private var editingNewComment = false

    /// 正在编辑的评论。
    private enum CommentTarget: Identifiable {
        case existing(CommentSummary)

        var id: UUID {
            switch self {
            case .existing(let comment): return comment.id
            }
        }
    }

    public init(model: CardDetailModel, refreshToken: Int = 0, pickCover: @escaping () -> Void) {
        self.model = model
        self.refreshToken = refreshToken
        self.pickCover = pickCover
    }

    public var body: some View {
        page
            .navigationBarTitleDisplayMode(.inline)
            // 导航栏跟页面底色一样：滚动时看不出来有个栏。
            .toolbarBackground(Palette.detailPage, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) { navigationTitle }
                ToolbarItem(placement: .primaryAction) { moreMenu }
            }
            .overlay { coverPreview }
    }

    /// 导航栏标题：看板名与当前列。
    ///
    /// 返回按钮用系统的：自己画一个圆形返回按钮会连侧滑返回手势一起丢掉。
    private var navigationTitle: some View {
        VStack(spacing: 1) {
            Text(model.detail?.boardName ?? "")
                .font(.headline)
                .foregroundStyle(Palette.detailInk)
            Text(model.detail?.columnName ?? "")
                .font(.caption2)
                .foregroundStyle(Palette.detailInk3)
        }
        .lineLimit(1)
    }

    /// 页面本体。用 `List` 但把它当滚动容器：行背景透明、行分隔线隐藏，
    /// 每一行自己画出分区的样子。这样清单条目的拖动排序仍然可用。
    private var page: some View {
        content
    }

    /// 可滚动的部分。
    private var content: some View {
        List {
            cardFaceRow
            notesRow
            commentsRows
            locationRow
            labelsRow
            checklistsRows
            dueDateRow
        }
        .listStyle(.plain)
        // 行内边距全清掉：分区自己管内边距，区块之间的细线才是整页宽的。
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        #if os(iOS)
        .scrollContentBackground(.hidden)
        #endif
        .background(Palette.detailPage)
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
        .sheet(isPresented: $editingNotes) {
            MarkdownEditorSheet(
                title: "描述",
                text: $model.notesDraft,
                onConfirm: {
                    notesCommitted = true
                    model.commitNotes()
                }
            )
            // 取消时恢复快照：取消就是不改，草稿不该被写回。
            .onDisappear {
                if !notesCommitted {
                    model.notesDraft = notesSnapshot
                }
                notesCommitted = false
            }
        }
        .sheet(isPresented: $editingNewComment) {
            MarkdownEditorSheet(
                title: "写评论",
                confirmTitle: "发送",
                text: $model.newComment,
                onConfirm: { model.addComment() }
            )
            // 取消时丢掉写了半截的草稿。
            .onDisappear { model.newComment = "" }
        }
        .sheet(item: $editingComment) { target in
            switch target {
            case .existing(let comment):
                MarkdownEditorSheet(
                    title: "编辑评论",
                    text: $model.editingCommentBody,
                    onConfirm: { model.commitEditingComment() }
                )
                // 取消时清掉编辑状态：否则下次编辑别的评论时会带着这次的草稿。
                .onDisappear { model.cancelEditingComment() }
            }
        }
    }

    /// 页面底色：浅灰。内容区块是白的，靠明度差分出层次。
    private var pageBackground: Color {
        Palette.detailPage
    }

    // MARK: - 卡片正面

    /// 顶部那张卡：跟列里看到的是同一张脸，只是标题可以改。
    ///
    /// 整页唯一保留卡片感的一块：封面加白底卡身，贴着页面左右边。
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
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        // 量出这一行的宽度，封面按它算高度。
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: DetailWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(DetailWidthKey.self) { coverWidth = $0 }
        .whiteBlock(gap: true)
    }

    /// 封面。有图就把菜单按钮压在右上角；没图给一块占位，点一下去选图。
    ///
    /// 按设定比例铺满宽度，跟列表里的卡片正面一样：列表里是按比例裁剪，
    /// 详情页再完整显示，两边看到的是同一张图的不同裁切，形状对得上。
    /// 要看完整的那张，点它开预览。
    @ViewBuilder
    private var coverArea: some View {
        if let image = model.coverImage {
            ZStack(alignment: .topTrailing) {
                image.resizable()
                    .scaledToFill()
                    .frame(width: coverWidth, height: coverWidth * coverRatio)
                    .clipped()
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
                    .foregroundStyle(Palette.detailInk2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .background(Palette.detailWash)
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.detailInk2)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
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
            // 多行 TextField 在 List 里收不到键盘输入（实测），
            // 单行输入框正常，所以标题按平台分开。
            TextField("标题", text: $model.titleDraft, axis: .vertical)
                .font(.title3.weight(.bold))
                .foregroundStyle(Palette.detailInk)
                .onSubmit { model.commitTitle() }
                .accessibilityIdentifier("card-title-field")
        }
    }

    /// 卡片正面的元信息行：到期日、清单进度、评论数。
    private var metaRow: some View {
        HStack(spacing: 14) {
            if let due = model.detail?.dueDate {
                Label(CardDateFormat.pill(due), systemImage: "clock")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk3)
            }
            if checklistTotal > 0 {
                Label("\(checklistDone)/\(checklistTotal)", systemImage: "checklist")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk3)
            }
            if let comments = model.detail?.comments, !comments.isEmpty {
                Label("\(comments.count)", systemImage: "bubble.left")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk3)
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

    /// 一个分区：标题在上，内容在下。整块白底。
    ///
    /// 区块之间靠留白分隔，不画细线：细线一多，整页看着是一堆横线。
    /// 留白处露出页面底色，块与块自然分开。细线只留在列表内部
    /// （评论之间、清单条目之间），那里它是在说「这是同一条列表」。
    private func section<Accessory: View, Content: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Palette.detailInk)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Palette.detailInk3)
                }
                Spacer(minLength: 8)
                accessory()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 10)
            content()
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
        .whiteBlock(gap: true)
    }

    /// 没有右侧动作的分区。
    private func section<Content: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        section(title, subtitle: subtitle, accessory: { EmptyView() }, content: content)
    }

    /// 分区顶部的一条细线。
    private var sectionLine: some View {
        Rectangle()
            .fill(Palette.detailLine)
            .frame(height: 1)
    }

    /// 位置：看板与列写在一行，「移动」是行末的菜单。
    private var locationRow: some View {
        section("位置", accessory: {
            Menu {
                ForEach(model.columns) { column in
                    Button(column.name) { model.move(to: column.id) }
                }
            } label: {
                Label("移动", systemImage: "arrow.right")
                    .font(.footnote.weight(.medium))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .foregroundStyle(Palette.detailInk2)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Palette.detailWash))
            .accessibilityIdentifier("move-menu")
        }) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.detail?.boardName ?? "")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Palette.detailInk)
                Text(model.detail?.columnName ?? "")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk2)
            }
        }
    }

    private var labelsRow: some View {
        section("标签", accessory: {
            Button("添加") { model.createAndAttachLabel() }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.detailInk2)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Palette.detailWash))
                .disabled(model.newLabelName.trimmingCharacters(in: .whitespaces).isEmpty)
        }) {
            let selected = Set((model.detail?.labels ?? []).map(\.id))
            if model.boardLabels.isEmpty {
                Text("这块看板还没有标签")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk3)
            } else {
                FlowRow(spacing: 8) {
                    ForEach(model.boardLabels) { label in
                        Button {
                            model.toggle(label.id)
                        } label: {
                            Text(label.name.isEmpty ? "  " : label.name)
                                .font(.footnote)
                                // 未选中时用正文的颜色，不用次级色：
                                // 药丸底是标签色压到 20% 透明度，深色下很暗，
                                // 次级色压在上面读不清。
                                .foregroundStyle(selected.contains(label.id) ? .white : Palette.detailInk)
                                .padding(.horizontal, 11)
                                .frame(height: 26)
                                .background(
                                    Capsule().fill(Color(hex: label.colorHex).opacity(selected.contains(label.id) ? 1 : 0.2))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("label-\(label.name)")
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("新建标签", text: $model.newLabelName)
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(Palette.detailSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Palette.detailLineStrong, lineWidth: 1)
                    }
                ColorPicker("", selection: Binding(
                    get: { Color(hex: model.newLabelColor) },
                    set: { model.newLabelColor = $0.hexString }
                ))
                .labelsHidden()
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var checklistsRows: some View {
        ForEach(model.detail?.checklists ?? []) { checklist in
            section("\(checklist.title)", subtitle: "\(checklist.done)/\(checklist.items.count)") {
                // 清单条目都在同一个 List 行里，List 的分隔线用不上，
                // 自己画一条。
                ForEach(Array(checklist.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(Palette.detailLine)
                            .frame(height: 1)
                    }
                    HStack(spacing: 12) {
                        Button {
                            model.toggleItem(item.id)
                        } label: {
                            Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                                .foregroundStyle(item.isCompleted ? Palette.completion : Palette.detailInk3)
                        }
                        .buttonStyle(.plain)
                        Text(item.text)
                            .font(.body)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? Palette.detailInk3 : Palette.detailInk)
                        Spacer()
                        Button {
                            model.deleteItem(item.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Palette.detailInk3)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 10)
                }
                .onMove { source, destination in
                    model.moveItems(in: checklist.id, from: source, to: destination)
                }

                HStack(spacing: 8) {
                    TextField("添加条目", text: Binding(
                        get: { model.itemDrafts[checklist.id] ?? "" },
                        set: { model.itemDrafts[checklist.id] = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(Palette.detailSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Palette.detailLineStrong, lineWidth: 1)
                    }
                    .onSubmit { model.addItem(to: checklist.id) }
                    Button("加入") { model.addItem(to: checklist.id) }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.detailInk2)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Palette.detailWash))
                }
                .padding(.top, 10)
            }
        }

        // 新增清单放在标题右侧：跟参考稿的「子问题 +」一个位置。
        section("清单", accessory: {
            Button {
                model.addChecklist()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.detailAccent)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().strokeBorder(Palette.detailAccent, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加清单")
            .accessibilityIdentifier("add-checklist")
        }) {
            EmptyView()
        }
    }

    private var dueDateRow: some View {
        section("到期日", accessory: {
            if model.detail?.dueDate != nil {
                Button("清除") { model.setDueDate(nil) }
                    .font(.footnote)
                    .foregroundStyle(Palette.detailAccent)
            }
        }) {
            if let due = model.detail?.dueDate {
                HStack(spacing: 12) {
                    Image(systemName: "calendar")
                        .foregroundStyle(Palette.detailInk3)
                    // 日期要能改，所以是真的 DatePicker：把它藏起来只留一行字，
                    // 日期就点不动了。
                    DatePicker("", selection: Binding(
                        get: { due },
                        set: { model.setDueDate($0) }
                    ), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                }
            } else {
                Button {
                    model.setDueDate(Calendar.current.startOfDay(for: .now))
                } label: {
                    Label("设置到期日", systemImage: "calendar")
                        .font(.body)
                        .foregroundStyle(Palette.detailInk2)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 描述：渲染后的 Markdown，右上角一个编辑入口。
    ///
    /// 不用「整块都是按钮」的做法：描述里可能有链接，套在按钮里链接就点不开了。
    private var notesRow: some View {
        section("描述", accessory: {
            Button {
                notesSnapshot = model.detail?.notes ?? ""
                editingNotes = true
            } label: {
                Text("编辑")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑描述")
            .accessibilityIdentifier("card-notes-field")
        }) {
            if let notes = model.detail?.notes, !notes.isEmpty {
                MarkdownView(notes, baseStyle: .callout)
            } else {
                Text("添加描述")
                    .font(.callout)
                    .foregroundStyle(Palette.detailInk3)
            }
        }
    }

    /// 评论。每条评论单独一行，这样 List 才能懒加载。
    ///
    /// 之前所有评论挤在一个 List 行里，行内的 `ForEach` 不懒加载，
    /// 五百条评论会一次性全部渲染。
    ///
    /// 整个评论区是一块：评论之间用细线分隔，它们是一串对话，
    /// 块与块之间才留白。
    @ViewBuilder
    private var commentsRows: some View {
        let comments = model.detail?.comments ?? []
        if comments.isEmpty {
            section("评论") {
                Text("还没有评论")
                    .font(.footnote)
                    .foregroundStyle(Palette.detailInk3)
                commentWriteButton
                    .padding(.top, 10)
            }
        } else {
            // 「评论」标题独占一行，位置跟其它分区的标题齐。
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("评论")
                        .font(.headline)
                        .foregroundStyle(Palette.detailInk)
                    Text("\(comments.count)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.detailInk3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)
            }
            .whiteBlock(gap: false)

            ForEach(Array(comments.enumerated()), id: \.element.id) { index, comment in
                commentRow(comment, isFirst: index == 0)
            }
            commentWriteRow
        }
    }

    /// 一条评论。
    private func commentRow(_ comment: CommentSummary, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 评论之间的细线。第一条上面不画，那是整块的开头。
            if !isFirst { sectionLine }
            VStack(alignment: .leading, spacing: 4) {
                MarkdownView(comment.body, baseStyle: .callout)
                HStack(spacing: 6) {
                    Text(CardDateFormat.relative(comment.createdAt))
                    if comment.isEdited { Text("已编辑") }
                }
                .font(.caption2)
                .foregroundStyle(Palette.detailInk3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .swipeActions {
                Button("编辑") { beginEditing(comment) }
                Button("删除", role: .destructive) { model.deleteComment(comment.id) }
            }
            .contextMenu {
                Button("编辑") { beginEditing(comment) }
                Button("删除", role: .destructive) { model.deleteComment(comment.id) }
            }
        }
        .whiteBlock(gap: false)
    }

    /// 写评论的入口。跟在评论列表末尾，不固定在页面底部。
    private var commentWriteRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLine
            commentWriteButton
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .whiteBlock(gap: true)
    }

    /// 写评论的按钮。一个按钮进编辑器。
    ///
    /// 评论正文是 Markdown，块级内容在单行输入框里写不了。
    private var commentWriteButton: some View {
        Button {
            editingNewComment = true
        } label: {
            Label("写评论", systemImage: "square.and.pencil")
                .font(.body)
                .foregroundStyle(Palette.detailInk3)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("comment-field")
    }

    /// 封面预览：整页盖住，图片按原始比例放到最大，点任意处关闭。
    ///
    /// 用原图而不是缩略图：缩略图最长边 600，放大看是糊的。
    @ViewBuilder
    private var coverPreview: some View {
        if isPreviewingCover, let image = model.coverOriginalImage ?? model.coverImage {
            ZStack {
                // 白底看图，跟详情页的底板一致。
                pageBackground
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
                        SheetCircleButton(systemImage: "xmark", title: "关闭") {
                            closePreview()
                        }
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

    /// 更多操作的菜单：导航栏里的菜单。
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
            // 系统给菜单按钮画了圆形底与描边（返回按钮也是这个样子），
            // 这里不再自己描一圈，否则是两层圈。
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("更多")
        .accessibilityIdentifier("card-menu")
    }

    /// 开始编辑一条评论。
    private func beginEditing(_ comment: CommentSummary) {
        model.beginEditingComment(comment)
        editingComment = .existing(comment)
    }
}

/// 把一块内容画成白底区块，下面留一段空隙。
///
/// 留白画在内容里，不靠 List 的行内边距：行内边距那一条露出来的是系统背景，
/// 不是页面底色（浅色下是白、深色下是黑）。浅色下系统背景跟白底块一样，
/// 缝就白搭了；深色下碰巧差得开，看着像是对的。
private extension View {
    func whiteBlock(gap: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            self
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.detailSurface)
                // 留白在白底之外，露出的是页面底色。
                .padding(.bottom, gap ? Metrics.detailBlockGap : 0)
        }
        .background(Palette.detailPage)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }
}

/// 详情页里量行宽用的偏好键。
private struct DetailWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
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
