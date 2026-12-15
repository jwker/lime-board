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
    /// 写失败或读失败报给界面，不再用 `try?` 吞掉。
    private let onError: (Error) -> Void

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
        undoPrompt: UndoPrompt? = nil,
        onError: ((Error) -> Void)? = nil
    ) {
        self.cardID = cardID
        self.repository = repository
        self.images = images
        self.undoPrompt = undoPrompt
        self.onError = onError ?? { _ in }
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

        let loaded: CardDetail?
        do {
            loaded = try repository.cardDetail(cardID)
        } catch {
            // 读失败保留上一份快照，不把页面清成空。
            onError(error)
            return
        }
        detail = loaded

        isApplying = true
        if !(preservingDrafts && hasTitleDraft) {
            titleDraft = loaded?.title ?? ""
            titleDirty = false
        }
        if !(preservingDrafts && hasNotesDraft) {
            notesDraft = loaded?.notes ?? ""
            notesDirty = false
        }
        isApplying = false

        if let boardID = loaded?.boardID {
            do {
                boardLabels = try repository.labelList(in: boardID)
            } catch {
                onError(error)
            }
            do {
                columns = try repository.columns(in: boardID)
            } catch {
                onError(error)
            }
        }
    }

    private func perform(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            return true
        } catch {
            onError(error)
            return false
        }
    }

    // MARK: - 基本字段

    @discardableResult
    public func commitTitle() -> Bool {
        // 归档的卡片不再写回草稿：它已经被收起来了，写了也看不见。
        guard !isArchived else { return true }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != detail?.title else {
            isApplying = true
            titleDraft = detail?.title ?? titleDraft
            isApplying = false
            titleDirty = false
            return true
        }
        guard perform({ try repository.setTitle(trimmed, of: cardID) }) else { return false }
        reload()
        return true
    }

    @discardableResult
    public func commitNotes() -> Bool {
        guard !isArchived else { return true }
        guard notesDraft != detail?.notes else {
            notesDirty = false
            return true
        }
        guard perform({ try repository.setNotes(notesDraft, of: cardID) }) else { return false }
        reload()
        return true
    }

    public func toggleCompleted() {
        guard perform({ try repository.toggleCompleted(cardID) }) else { return }
        reload()
    }

    public func setDueDate(_ date: Date?) {
        guard perform({ try repository.setDueDate(date, of: cardID) }) else { return }
        reload()
    }

    // MARK: - 位置

    public func move(to columnID: UUID) {
        guard perform({ _ = try repository.moveCard(cardID, to: columnID, at: Int.max) }) else { return }
        reload()
    }

    // MARK: - 标签

    public func toggle(_ labelID: UUID) {
        guard perform({ try repository.toggleLabel(labelID, on: cardID) }) else { return }
        reload()
    }

    public func createAndAttachLabel() {
        guard let boardID = detail?.boardID else { return }
        let name = newLabelName.trimmingCharacters(in: .whitespacesAndNewlines)
        // 创建标签与贴到卡片是一个动作：中途失败要一起回滚，不能留下一个孤儿标签。
        let ok = perform {
            try repository.performTransaction {
                let id = try repository.createLabel(in: boardID, colorHex: newLabelColor, name: name)
                try repository.toggleLabel(id, on: cardID)
            }
        }
        guard ok else { return }
        newLabelName = ""
        reload()
    }

    // MARK: - 清单

    public func addChecklist() {
        guard perform({ _ = try repository.createChecklist(in: cardID, title: "清单") }) else { return }
        reload()
    }

    public func deleteChecklist(_ id: UUID) {
        guard perform({ try repository.deleteChecklist(id) }) else { return }
        reload()
    }

    public func addItem(to checklistID: UUID) {
        let text = (itemDrafts[checklistID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard perform({ _ = try repository.addItem(to: checklistID, text: text) }) else { return }
        itemDrafts[checklistID] = ""
        reload()
    }

    public func toggleItem(_ id: UUID) {
        guard perform({ try repository.toggleItem(id) }) else { return }
        reload()
    }

    /// 拖动排序：把清单里的条目按新顺序写回。整组在一个事务里，要么全成要么不动。
    public func moveItems(in checklistID: UUID, from source: IndexSet, to destination: Int) {
        guard var items = detail?.checklists.first(where: { $0.id == checklistID })?.items else { return }
        items.move(fromOffsets: source, toOffset: destination)
        let orderedIDs = items.map(\.id)
        let ok = perform {
            try repository.performTransaction {
                for (index, id) in orderedIDs.enumerated() {
                    try repository.moveItem(id, to: index)
                }
            }
        }
        if ok {
            reload()
        } else {
            // 失败时让视图重新按旧快照排回去，不保留拖动后的假顺序。
            detail = detail
        }
    }

    public func deleteItem(_ id: UUID) {
        guard perform({ try repository.deleteItem(id) }) else { return }
        reload()
    }

    // MARK: - 评论

    public func addComment() {
        let text = newComment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard perform({ _ = try repository.addComment(to: cardID, body: text) }) else { return }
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
            guard perform({ try repository.editComment(id, body: text) }) else { return }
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
        guard perform({ try repository.deleteComment(id) }) else { return }
        reload()
    }

    // MARK: - 封面与归档

    public func setCoverAspect(_ aspect: CoverAspect) {
        guard let name = detail?.coverImageName else { return }
        guard perform({ try repository.setCover(name, aspect: aspect, of: cardID) }) else { return }
        reload()
    }

    public func setCover(name: String, aspect: CoverAspect) {
        guard perform({ try repository.setCover(name, aspect: aspect, of: cardID) }) else { return }
        reload()
    }

    public func removeCover() {
        guard perform({ try repository.setCover(nil, aspect: nil, of: cardID) }) else { return }
        reload()
    }

    public func archive() {
        // 先把草稿写回去：归档之后这张卡就收起来了，没提交的输入会跟着一起收进去。
        guard commitTitle(), commitNotes() else { return }
        guard perform({ try repository.archiveCard(cardID) }) else { return }
        undoPrompt?.register(.archive(ObjectRef(.card, cardID), name: detail?.title ?? "卡片"))
    }
}
