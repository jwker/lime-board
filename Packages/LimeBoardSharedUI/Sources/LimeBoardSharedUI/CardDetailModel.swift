import LimeBoardCore
import SwiftUI

/// 卡片详情的状态与动作。界面只管排版，写操作全部经过仓储。
@MainActor
@Observable
public final class CardDetailModel {
    private let repository: SwiftDataBoardRepository
    private let images: MediaImages
    /// 归档卡片时把可撤销的动作登记到这里，由看板页的提示条显示。
    private let undoPrompt: UndoPrompt?

    public let cardID: UUID
    public private(set) var detail: CardDetail?
    public private(set) var boardLabels: [LabelSummary] = []
    public private(set) var columns: [ColumnSummary] = []

    /// 编辑中的草稿。提交后由 reload 拉回真实数据。
    /// `didSet` 里打脏标记，`apply` 写回时用 `isApplying` 跳过。
    public var titleDraft: String = "" {
        didSet { if !isApplying, titleDraft != oldValue { titleDirty = true } }
    }
    public var notesDraft: String = "" {
        didSet { if !isApplying, notesDraft != oldValue { notesDirty = true } }
    }
    private var titleDirty = false
    private var notesDirty = false
    private var isApplying = false
    public var newComment: String = ""
    public var newLabelName: String = ""
    public var newLabelColor: String = "#4E8FD6"
    public var itemDrafts: [UUID: String] = [:]
    /// 正在编辑的评论（nil 表示没在编辑）。
    public var editingCommentID: UUID?
    public var editingCommentBody: String = ""

    public init(
        cardID: UUID,
        repository: SwiftDataBoardRepository,
        images: MediaImages,
        undoPrompt: UndoPrompt? = nil
    ) {
        self.cardID = cardID
        self.repository = repository
        self.images = images
        self.undoPrompt = undoPrompt
        reload()
    }

    public var coverImage: Image? {
        detail?.coverImageName.flatMap(images.coverImage(named:))
    }

    /// 封面原图。放大预览用，缩略图放大是糊的。
    public var coverOriginalImage: Image? {
        detail?.coverImageName.flatMap(images.coverOriginalImage(named:))
    }

    /// 描述或评论里的附件原图。放大预览用。
    public func attachmentImage(named name: String) -> Image? {
        images.attachmentImage(named: name)
    }

    /// 卡片已被归档。本机归档与另一端归档都算。
    ///
    /// 归档后这张卡不该再能编辑：详情页据此盖上「卡片已归档」并停掉草稿写回。
    public var isArchived: Bool {
        detail?.archivedAt != nil
    }

    public func reload() {
        apply(preservingDrafts: false)
    }

    /// 远端有变化时调用：标题或描述有未提交的输入就不覆盖它们。
    ///
    /// 其余字段（标签、清单、评论、到期时间）照常重读——那些没有草稿概念。
    public func reloadPreservingDrafts() {
        apply(preservingDrafts: true)
    }

    private func apply(preservingDrafts: Bool) {
        // 用显式的脏标记判断，不比较字符串：输入更新绑定是异步的，
        // 刷新如果抢在绑定更新之前跑，比较会读到旧值，把刚输入的字重置回去。
        let hasTitleDraft = titleDirty
        let hasNotesDraft = notesDirty

        detail = try? repository.cardDetail(cardID)

        isApplying = true
        if !(preservingDrafts && hasTitleDraft) {
            titleDraft = detail?.title ?? ""
            titleDirty = false
        }
        if !(preservingDrafts && hasNotesDraft) {
            notesDraft = detail?.notes ?? ""
            notesDirty = false
        }
        isApplying = false

        if let boardID = detail?.boardID {
            boardLabels = (try? repository.labelList(in: boardID)) ?? []
            columns = (try? repository.columns(in: boardID)) ?? []
        }
    }

    // MARK: - 基本字段

    public func commitTitle() {
        // 归档的卡片不再写回草稿：它已经被收起来了，写了也看不见。
        guard !isArchived else { return }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != detail?.title else {
            isApplying = true
            titleDraft = detail?.title ?? titleDraft
            isApplying = false
            titleDirty = false
            return
        }
        try? repository.setTitle(trimmed, of: cardID)
        reload()
    }

    public func commitNotes() {
        guard !isArchived else { return }
        guard notesDraft != detail?.notes else { return }
        try? repository.setNotes(notesDraft, of: cardID)
        reload()
    }

    public func toggleCompleted() {
        try? repository.toggleCompleted(cardID)
        reload()
    }

    public func setDueDate(_ date: Date?) {
        try? repository.setDueDate(date, of: cardID)
        reload()
    }

    // MARK: - 位置

    public func move(to columnID: UUID) {
        _ = try? repository.moveCard(cardID, to: columnID, at: Int.max)
        reload()
    }

    // MARK: - 标签

    public func toggle(_ labelID: UUID) {
        try? repository.toggleLabel(labelID, on: cardID)
        reload()
    }

    public func createAndAttachLabel() {
        guard let boardID = detail?.boardID else { return }
        let name = newLabelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = try? repository.createLabel(in: boardID, colorHex: newLabelColor, name: name) else { return }
        try? repository.toggleLabel(id, on: cardID)
        newLabelName = ""
        reload()
    }

    // MARK: - 清单

    public func addChecklist() {
        _ = try? repository.createChecklist(in: cardID, title: "清单")
        reload()
    }

    public func deleteChecklist(_ id: UUID) {
        try? repository.deleteChecklist(id)
        reload()
    }

    public func addItem(to checklistID: UUID) {
        let text = (itemDrafts[checklistID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        _ = try? repository.addItem(to: checklistID, text: text)
        itemDrafts[checklistID] = ""
        reload()
    }

    public func toggleItem(_ id: UUID) {
        try? repository.toggleItem(id)
        reload()
    }

    /// 拖动排序：把清单里的条目按新顺序写回。
    public func moveItems(in checklistID: UUID, from source: IndexSet, to destination: Int) {
        guard var items = detail?.checklists.first(where: { $0.id == checklistID })?.items else { return }
        items.move(fromOffsets: source, toOffset: destination)
        for (index, item) in items.enumerated() {
            try? repository.moveItem(item.id, to: index)
        }
        reload()
    }

    public func deleteItem(_ id: UUID) {
        try? repository.deleteItem(id)
        reload()
    }

    // MARK: - 评论

    public func addComment() {
        let text = newComment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        _ = try? repository.addComment(to: cardID, body: text)
        newComment = ""
        reload()
    }

    public func beginEditingComment(_ comment: CommentSummary) {
        editingCommentID = comment.id
        editingCommentBody = comment.body
    }

    public func commitEditingComment() {
        guard let id = editingCommentID else { return }
        let text = editingCommentBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            try? repository.editComment(id, body: text)
        }
        editingCommentID = nil
        editingCommentBody = ""
        reload()
    }

    public func cancelEditingComment() {
        editingCommentID = nil
        editingCommentBody = ""
    }

    public func deleteComment(_ id: UUID) {
        try? repository.deleteComment(id)
        reload()
    }

    // MARK: - 封面与归档

    public func setCoverAspect(_ aspect: CoverAspect) {
        guard let name = detail?.coverImageName else { return }
        try? repository.setCover(name, aspect: aspect, of: cardID)
        reload()
    }

    public func setCover(name: String, aspect: CoverAspect) {
        try? repository.setCover(name, aspect: aspect, of: cardID)
        reload()
    }

    public func removeCover() {
        try? repository.setCover(nil, aspect: nil, of: cardID)
        reload()
    }

    public func archive() {
        // 先把草稿写回去：归档之后这张卡就收起来了，没提交的输入会跟着一起收进去。
        commitTitle()
        commitNotes()
        do {
            try repository.archiveCard(cardID)
        } catch {
            return
        }
        undoPrompt?.register(.archive(ObjectRef(.card, cardID), name: detail?.title ?? "卡片"))
    }
}
