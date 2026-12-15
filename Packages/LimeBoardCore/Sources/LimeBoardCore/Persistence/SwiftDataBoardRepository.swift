import Foundation
import SwiftData

/// 仓储的 SwiftData 实现。所有读写都在主线程完成，视图不接触 `ModelContext`。
@MainActor
public final class SwiftDataBoardRepository: BoardRepository {
    /// 必须持有容器：`ModelContext` 不保证容器存活，容器被释放后下次查询会崩。
    private let container: ModelContainer
    private let context: ModelContext
    private let clock: @Sendable () -> Date
    /// 每次成功落盘后调用，把这次改动的对象交给待上传账本。
    private let onWrite: (@MainActor ([SyncChange]) -> Void)?
    /// 实际落盘与回滚。测试注入失败，生产就是 `context.save()` / `context.rollback()`。
    private let persist: @MainActor (ModelContext) throws -> Void
    private let rollbackHandler: @MainActor (ModelContext) throws -> Void
    /// 事务嵌套层数。大于零时内层 `save()` 只把改动留在 context 里，等最外层统一提交。
    private var transactionDepth = 0
    /// 事务里出过错。SwiftData 没有 savepoint，出错就只能整段回滚，不允许吞掉继续提交。
    private var transactionPoisoned = false
    /// 回滚本身失败后不再接受任何写入，避免在状态不明的 context 上继续改。
    private var isUnusable = false

    /// 时间来源可以注入，测试里用固定值获得可断言的顺序与时间戳。
    public init(
        container: ModelContainer,
        clock: @escaping @Sendable () -> Date = { .now },
        onWrite: (@MainActor ([SyncChange]) -> Void)? = nil,
        persist: (@MainActor (ModelContext) throws -> Void)? = nil,
        rollback: (@MainActor (ModelContext) throws -> Void)? = nil
    ) {
        self.container = container
        context = container.mainContext
        self.clock = clock
        self.onWrite = onWrite
        self.persist = persist ?? { try $0.save() }
        rollbackHandler = rollback ?? { $0.rollback() }
        // 事务期间不能由 run loop 自动落盘，否则「整段成功或整段失败」就不成立。
        context.autosaveEnabled = false
    }

    private var now: Date { clock() }

    // MARK: - 存取基础

    private func save() throws {
        guard !isUnusable else { throw RepositoryError.saveFailed }
        if transactionDepth > 0 {
            guard !transactionPoisoned else { throw RepositoryError.saveFailed }
            return
        }
        guard context.hasChanges else { return }
        // 改动清单必须在保存之前取：保存之后 insertedModelsArray 这些队列就清空了。
        let changes = Self.changes(
            inserted: context.insertedModelsArray,
            changed: context.changedModelsArray,
            deleted: context.deletedModelsArray,
            at: now
        )
        do {
            try persist(context)
        } catch {
            rollbackAfterFailure()
            throw RepositoryError.saveFailed
        }
        guard !changes.isEmpty else { return }
        onWrite?(changes)
    }

    /// 把多步写入合成一次落盘。任何一步抛错（包括被调用方吞掉的嵌套事务错误）
    /// 都会回滚整段，不会留下半成品。事务内创建的 ID 在回滚后失效。
    ///
    /// 只放在具体仓储上，不进 `BoardRepository` 协议，免得测试替身跟着改。
    public func performTransaction<T>(_ body: () throws -> T) throws -> T {
        guard !isUnusable else { throw RepositoryError.saveFailed }
        if transactionDepth > 0 {
            guard !transactionPoisoned else { throw RepositoryError.saveFailed }
            transactionDepth += 1
            do {
                let result = try body()
                transactionDepth -= 1
                if transactionPoisoned { throw RepositoryError.saveFailed }
                return result
            } catch {
                transactionDepth -= 1
                transactionPoisoned = true
                throw error
            }
        }

        transactionDepth = 1
        transactionPoisoned = false
        let result: T
        do {
            result = try body()
            if transactionPoisoned { throw RepositoryError.saveFailed }
        } catch {
            transactionDepth = 0
            transactionPoisoned = false
            rollbackAfterFailure()
            throw error
        }
        transactionDepth = 0
        guard context.hasChanges else { return result }
        let changes = Self.changes(
            inserted: context.insertedModelsArray,
            changed: context.changedModelsArray,
            deleted: context.deletedModelsArray,
            at: now
        )
        do {
            try persist(context)
        } catch {
            rollbackAfterFailure()
            throw RepositoryError.saveFailed
        }
        if !changes.isEmpty {
            onWrite?(changes)
        }
        return result
    }

    private func rollbackAfterFailure() {
        do {
            try rollbackHandler(context)
        } catch {
            isUnusable = true
        }
    }

    /// 把一次保存里的改动汇总成账本条目。同一个对象只留一条，删除优先：
    /// 一次保存里既改过又删掉的对象，按删除记。
    nonisolated static func changes(
        inserted: [any PersistentModel],
        changed: [any PersistentModel],
        deleted: [any PersistentModel],
        at date: Date
    ) -> [SyncChange] {
        var byIdentity: [String: SyncChange] = [:]
        func add(_ model: any PersistentModel, isDeletion: Bool) {
            guard let change = SyncChange(model: model, changedAt: date, isDeletion: isDeletion) else { return }
            if let existing = byIdentity[change.identity], existing.isDeletion, !isDeletion { return }
            byIdentity[change.identity] = change
        }
        inserted.forEach { add($0, isDeletion: false) }
        changed.forEach { add($0, isDeletion: false) }
        deleted.forEach { add($0, isDeletion: true) }
        return Array(byIdentity.values)
    }

    private func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RepositoryError.emptyName }
        return trimmed
    }

    private func spaceModel(_ id: UUID) throws -> Space {
        var descriptor = FetchDescriptor<Space>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("空间")
        }
        return model
    }

    private func boardModel(_ id: UUID) throws -> Board {
        var descriptor = FetchDescriptor<Board>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("看板")
        }
        return model
    }

    private func columnModel(_ id: UUID) throws -> BoardColumn {
        var descriptor = FetchDescriptor<BoardColumn>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("列")
        }
        return model
    }

    private func cardModel(_ id: UUID) throws -> Card {
        var descriptor = FetchDescriptor<Card>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("卡片")
        }
        return model
    }

    private func labelModel(_ id: UUID) throws -> Label {
        var descriptor = FetchDescriptor<Label>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("标签")
        }
        return model
    }

    private func checklistModel(_ id: UUID) throws -> Checklist {
        var descriptor = FetchDescriptor<Checklist>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("清单")
        }
        return model
    }

    private func itemModel(_ id: UUID) throws -> ChecklistItem {
        var descriptor = FetchDescriptor<ChecklistItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("清单条目")
        }
        return model
    }

    private func commentModel(_ id: UUID) throws -> Comment {
        var descriptor = FetchDescriptor<Comment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound("评论")
        }
        return model
    }

    private func allSpaces() throws -> [Space] {
        try context.fetch(FetchDescriptor<Space>()).filter { $0.archivedAt == nil }
    }

    // MARK: - 排序

    /// 把 `item` 放到 `siblings`（不含自己）的第 `index` 位。
    ///
    /// 落位与最终排序用的是同一个比较器，算出来的位置与排出来的顺序一定对得上。
    /// 两个边界之间没有空间时，对整组重新分配排序键，这是低频路径。
    private func place<T: Sortable>(_ item: T, at index: Int, among siblings: [T]) {
        let ordered = siblings.sorted { $0.sortIdentity < $1.sortIdentity }
        let position = min(max(index, 0), ordered.count)
        let lower = position > 0 ? SortKey(raw: ordered[position - 1].sortKey) : nil
        let upper = position < ordered.count ? SortKey(raw: ordered[position].sortKey) : nil

        if let key = SortKey.between(lower, upper) {
            item.sortKey = key.raw
            return
        }

        var resequenced = ordered
        resequenced.insert(item, at: position)
        let fresh = SortKey.resequenced(count: resequenced.count)
        for (model, key) in zip(resequenced, fresh) {
            model.sortKey = key.raw
        }
    }

    private func archived<T: Archivable>(_ model: T) {
        model.archivedAt = now
        model.updatedAt = now
    }

    // MARK: - 空间

    @discardableResult
    public func createSpace(name: String) throws -> UUID {
        let space = Space(name: try validatedName(name), sortKey: "", createdAt: now)
        let siblings = try allSpaces()
        context.insert(space)
        place(space, at: siblings.count, among: siblings)
        try save()
        return space.id
    }

    public func renameSpace(_ id: UUID, to name: String) throws {
        let space = try spaceModel(id)
        space.name = try validatedName(name)
        space.updatedAt = now
        try save()
    }

    public func moveSpace(_ id: UUID, to index: Int) throws {
        let space = try spaceModel(id)
        let siblings = try allSpaces().filter { $0.id != id }
        place(space, at: index, among: siblings)
        space.updatedAt = now
        try save()
    }

    public func archiveSpace(_ id: UUID) throws {
        let space = try spaceModel(id)
        archived(space)
        try save()
    }

    /// 只给导入收尾用：所有看板都失败时删掉刚建出来的空空间。
    /// 不是通用的删除入口——空间里只要还有一块看板就拒绝。
    @discardableResult
    func deleteSpaceIfEmpty(_ id: UUID) throws -> Bool {
        let space = try spaceModel(id)
        guard (space.boards ?? []).isEmpty else { return false }
        context.delete(space)
        try save()
        return true
    }

    public func spaceList() throws -> [SpaceSummary] {
        try allSpaces()
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { space in
                SpaceSummary(
                    id: space.id,
                    name: space.name,
                    archivedAt: space.archivedAt,
                    boardCount: (space.boards ?? []).filter { $0.archivedAt == nil }.count
                )
            }
    }

    public func archivedSpaces() throws -> [SpaceSummary] {
        try context.fetch(FetchDescriptor<Space>())
            .filter { $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
            .map { space in
                SpaceSummary(
                    id: space.id,
                    name: space.name,
                    archivedAt: space.archivedAt,
                    boardCount: (space.boards ?? []).count
                )
            }
    }

    // MARK: - 看板

    @discardableResult
    public func createBoard(name: String, in spaceID: UUID, background: BoardBackground) throws -> UUID {
        let space = try spaceModel(spaceID)
        let board = Board(name: try validatedName(name), sortKey: "", background: background, createdAt: now)
        let siblings = (space.boards ?? []).filter { $0.archivedAt == nil }
        context.insert(board)
        board.space = space
        place(board, at: siblings.count, among: siblings)
        try save()
        return board.id
    }

    public func renameBoard(_ id: UUID, to name: String) throws {
        let board = try boardModel(id)
        board.name = try validatedName(name)
        board.updatedAt = now
        try save()
    }

    public func moveBoard(_ id: UUID, to index: Int) throws {
        let board = try boardModel(id)
        let siblings = (board.space?.boards ?? []).filter { $0.id != id && $0.archivedAt == nil }
        place(board, at: index, among: siblings)
        board.updatedAt = now
        try save()
    }

    public func setBackground(_ background: BoardBackground, for boardID: UUID) throws {
        let board = try boardModel(boardID)
        board.background = background
        board.updatedAt = now
        try save()
    }

    public func toggleStar(_ boardID: UUID) throws {
        let board = try boardModel(boardID)
        board.isStarred.toggle()
        board.updatedAt = now
        try save()
    }

    public func setLastOpened(_ date: Date?, for boardID: UUID) throws {
        let board = try boardModel(boardID)
        board.lastOpenedAt = date
        board.updatedAt = now
        try save()
    }

    public func archiveBoard(_ id: UUID) throws {
        let board = try boardModel(id)
        archived(board)
        try save()
    }

    public func boards(in spaceID: UUID) throws -> [BoardSummary] {
        let space = try spaceModel(spaceID)
        return (space.boards ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map(summary(of:))
    }

    public func archivedBoards(in spaceID: UUID) throws -> [BoardSummary] {
        let space = try spaceModel(spaceID)
        return (space.boards ?? [])
            .filter { $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
            .map(summary(of:))
    }

    public func board(_ id: UUID) throws -> BoardSummary? {
        guard let board = try context.fetch(
            FetchDescriptor<Board>(predicate: #Predicate { $0.id == id })
        ).first else { return nil }
        return summary(of: board)
    }

    private func summary(of board: Board) -> BoardSummary {
        BoardSummary(
            id: board.id,
            spaceID: board.space?.id,
            name: board.name,
            background: board.background,
            isStarred: board.isStarred,
            lastOpenedAt: board.lastOpenedAt,
            archivedAt: board.archivedAt,
            columnCount: (board.columns ?? []).filter { $0.archivedAt == nil }.count,
            cardCount: (board.columns ?? [])
                .filter { $0.archivedAt == nil }
                .reduce(0) { $0 + ($1.cards ?? []).filter { $0.archivedAt == nil }.count }
        )
    }

    // MARK: - 列

    @discardableResult
    public func createColumn(name: String, in boardID: UUID) throws -> UUID {
        let board = try boardModel(boardID)
        let column = BoardColumn(name: try validatedName(name), sortKey: "", createdAt: now)
        let siblings = (board.columns ?? []).filter { $0.archivedAt == nil }
        context.insert(column)
        column.board = board
        place(column, at: siblings.count, among: siblings)
        try save()
        return column.id
    }

    public func renameColumn(_ id: UUID, to name: String) throws {
        let column = try columnModel(id)
        column.name = try validatedName(name)
        column.updatedAt = now
        try save()
    }

    public func moveColumn(_ id: UUID, to index: Int) throws {
        let column = try columnModel(id)
        let siblings = (column.board?.columns ?? []).filter { $0.id != id && $0.archivedAt == nil }
        place(column, at: index, among: siblings)
        column.updatedAt = now
        try save()
    }

    public func archiveColumn(_ id: UUID) throws {
        let column = try columnModel(id)
        archived(column)
        try save()
    }

    public func columns(in boardID: UUID) throws -> [ColumnSummary] {
        let board = try boardModel(boardID)
        return (board.columns ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map(summary(of:))
    }

    public func archivedColumns(in boardID: UUID) throws -> [ColumnSummary] {
        let board = try boardModel(boardID)
        return (board.columns ?? [])
            .filter { $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
            .map(summary(of:))
    }

    public func column(_ id: UUID) throws -> ColumnSummary? {
        var descriptor = FetchDescriptor<BoardColumn>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let column = try context.fetch(descriptor).first else { return nil }
        return summary(of: column)
    }

    private func summary(of column: BoardColumn) -> ColumnSummary {
        ColumnSummary(
            id: column.id,
            boardID: column.board?.id,
            name: column.name,
            cardCount: (column.cards ?? []).filter { $0.archivedAt == nil }.count,
            archivedAt: column.archivedAt
        )
    }

    // MARK: - 卡片

    @discardableResult
    public func createCard(title: String, in columnID: UUID) throws -> UUID {
        let column = try columnModel(columnID)
        let card = Card(title: try validatedName(title), sortKey: "", createdAt: now)
        let siblings = (column.cards ?? []).filter { $0.archivedAt == nil }
        context.insert(card)
        card.column = column
        place(card, at: siblings.count, among: siblings)
        try save()
        return card.id
    }

    public func setTitle(_ title: String, of cardID: UUID) throws {
        let card = try cardModel(cardID)
        card.title = try validatedName(title)
        card.updatedAt = now
        try save()
    }

    public func setNotes(_ notes: String, of cardID: UUID) throws {
        let card = try cardModel(cardID)
        card.notes = notes
        card.updatedAt = now
        try save()
    }

    public func setDueDate(_ date: Date?, of cardID: UUID) throws {
        let card = try cardModel(cardID)
        card.dueDate = date
        card.updatedAt = now
        try save()
    }

    public func toggleCompleted(_ cardID: UUID) throws {
        let card = try cardModel(cardID)
        card.isCompleted.toggle()
        card.updatedAt = now
        try save()
    }

    public func setCover(_ imageName: String?, aspect: CoverAspect?, of cardID: UUID) throws {
        let card = try cardModel(cardID)
        card.coverImageName = imageName
        card.coverAspect = imageName == nil ? nil : (aspect ?? .wide)
        card.updatedAt = now
        try save()
    }

    @discardableResult
    public func moveCard(_ cardID: UUID, to columnID: UUID, at index: Int) throws -> CardMove {
        let card = try cardModel(cardID)
        let destination = try columnModel(columnID)

        let sourceSiblings = (card.column?.cards ?? [])
            .filter { $0.id != cardID && $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
        let sourceIndex = sourceSiblings.firstIndex { card.sortIdentity < $0.sortIdentity } ?? sourceSiblings.count

        let move = CardMove(
            cardID: cardID,
            sourceColumnID: card.column?.id,
            sourceIndex: sourceIndex,
            destinationColumnID: columnID,
            destinationIndex: index
        )

        let destinationSiblings = (destination.cards ?? []).filter { $0.id != cardID && $0.archivedAt == nil }
        card.column = destination
        place(card, at: index, among: destinationSiblings)
        card.updatedAt = now
        try save()
        return move
    }

    public func archiveCard(_ id: UUID) throws {
        let card = try cardModel(id)
        archived(card)
        try save()
    }

    public func cards(inColumn columnID: UUID) throws -> [CardSummary] {
        let column = try columnModel(columnID)
        return (column.cards ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map(summary(of:))
    }

    public func archivedCards(in boardID: UUID) throws -> [CardSummary] {
        let board = try boardModel(boardID)
        return (board.columns ?? [])
            .flatMap { $0.cards ?? [] }
            .filter { $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
            .map(summary(of:))
    }

    public func cardDetail(_ cardID: UUID) throws -> CardDetail? {
        let descriptor = FetchDescriptor<Card>(predicate: #Predicate { $0.id == cardID })
        guard let card = try context.fetch(descriptor).first else { return nil }
        return CardDetail(
            id: card.id,
            columnID: card.column?.id,
            columnName: card.column?.name ?? "",
            boardID: card.column?.board?.id,
            boardName: card.column?.board?.name ?? "",
            title: card.title,
            notes: card.notes,
            coverImageName: card.coverImageName,
            coverAspect: card.coverAspect,
            dueDate: card.dueDate,
            isCompleted: card.isCompleted,
            labels: visibleLabels(of: card).map(summary(of:)),
            checklists: (card.checklists ?? [])
                .sorted { $0.sortIdentity < $1.sortIdentity }
                .map { checklist in
                    ChecklistSummary(
                        id: checklist.id,
                        title: checklist.title,
                        items: (checklist.items ?? [])
                            .sorted { $0.sortIdentity < $1.sortIdentity }
                            .map { ChecklistItemSummary(id: $0.id, text: $0.text, isCompleted: $0.isCompleted) }
                    )
                },
            // 后评论的在下方（跟聊天记录一致，从上往下读）。
            comments: (card.comments ?? [])
                .sorted { $0.createdAt < $1.createdAt }
                .map {
                    CommentSummary(
                        id: $0.id,
                        body: $0.body,
                        isEdited: $0.isEdited,
                        createdAt: $0.createdAt,
                        updatedAt: $0.updatedAt
                    )
                },
            archivedAt: card.archivedAt
        )
    }

    private func visibleLabels(of card: Card) -> [Label] {
        (card.labels ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
    }

    private func summary(of card: Card) -> CardSummary {
        let labels = visibleLabels(of: card)
        let progress = card.checklistProgress
        return CardSummary(
            id: card.id,
            columnID: card.column?.id,
            title: card.title,
            coverImageName: card.coverImageName,
            coverAspect: card.coverAspect,
            dueDate: card.dueDate,
            isCompleted: card.isCompleted,
            labelColors: labels.prefix(RepositoryLimits.visibleLabelBars).map(\.colorHex),
            labelCount: labels.count,
            checklistDone: progress.done,
            checklistTotal: progress.total,
            commentCount: (card.comments ?? []).count,
            archivedAt: card.archivedAt
        )
    }

    // MARK: - 标签

    @discardableResult
    public func createLabel(in boardID: UUID, colorHex: String, name: String) throws -> UUID {
        let board = try boardModel(boardID)
        let siblings = (board.labels ?? []).filter { $0.archivedAt == nil }
        guard siblings.count < RepositoryLimits.labelsPerBoard else {
            throw RepositoryError.limitReached("每块看板最多 \(RepositoryLimits.labelsPerBoard) 个标签")
        }
        let label = Label(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            colorHex: colorHex,
            sortKey: "",
            createdAt: now
        )
        context.insert(label)
        label.board = board
        place(label, at: siblings.count, among: siblings)
        try save()
        return label.id
    }

    public func updateLabel(_ id: UUID, colorHex: String, name: String) throws {
        let label = try labelModel(id)
        label.colorHex = colorHex
        label.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        label.updatedAt = now
        try save()
    }

    public func toggleLabel(_ labelID: UUID, on cardID: UUID) throws {
        let card = try cardModel(cardID)
        let label = try labelModel(labelID)
        // 关系是可选数组，先取出副本再改，最后整体写回。
        // 不能用 `card.labels?.append(...)`：可选链在值为 nil 时会静默跳过写入。
        var labels = card.labels ?? []
        if let index = labels.firstIndex(where: { $0.id == labelID }) {
            labels.remove(at: index)
        } else {
            guard label.archivedAt == nil else { throw RepositoryError.notFound("标签") }
            guard visibleLabels(of: card).count < RepositoryLimits.labelsPerCard else {
                throw RepositoryError.limitReached("每张卡片最多 \(RepositoryLimits.labelsPerCard) 个标签")
            }
            labels.append(label)
        }
        card.labels = labels
        card.updatedAt = now
        try save()
    }

    public func moveLabel(_ id: UUID, to index: Int) throws {
        let label = try labelModel(id)
        let siblings = (label.board?.labels ?? []).filter { $0.id != id && $0.archivedAt == nil }
        place(label, at: index, among: siblings)
        label.updatedAt = now
        try save()
    }

    public func archiveLabel(_ id: UUID) throws {
        let label = try labelModel(id)
        archived(label)
        try save()
    }

    public func labelList(in boardID: UUID) throws -> [LabelSummary] {
        let board = try boardModel(boardID)
        return (board.labels ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map(summary(of:))
    }

    public func archivedLabels(in boardID: UUID) throws -> [LabelSummary] {
        let board = try boardModel(boardID)
        return (board.labels ?? [])
            .filter { $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
            .map(summary(of:))
    }

    private func summary(of label: Label) -> LabelSummary {
        LabelSummary(
            id: label.id,
            name: label.name,
            colorHex: label.colorHex,
            archivedAt: label.archivedAt
        )
    }

    // MARK: - 清单

    @discardableResult
    public func createChecklist(in cardID: UUID, title: String) throws -> UUID {
        let card = try cardModel(cardID)
        let siblings = (card.checklists ?? []).sorted { $0.sortIdentity < $1.sortIdentity }
        guard siblings.count < RepositoryLimits.checklistsPerCard else {
            throw RepositoryError.limitReached("每张卡片最多 \(RepositoryLimits.checklistsPerCard) 个清单")
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let checklist = Checklist(title: trimmed.isEmpty ? "清单" : trimmed, sortKey: "", createdAt: now)
        context.insert(checklist)
        checklist.card = card
        place(checklist, at: siblings.count, among: siblings)
        card.updatedAt = now
        try save()
        return checklist.id
    }

    public func renameChecklist(_ id: UUID, to title: String) throws {
        let checklist = try checklistModel(id)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        checklist.title = trimmed.isEmpty ? "清单" : trimmed
        checklist.updatedAt = now
        try save()
    }

    public func deleteChecklist(_ id: UUID) throws {
        let checklist = try checklistModel(id)
        context.delete(checklist)
        try save()
    }

    @discardableResult
    public func addItem(to checklistID: UUID, text: String) throws -> UUID {
        let checklist = try checklistModel(checklistID)
        let siblings = (checklist.items ?? []).sorted { $0.sortIdentity < $1.sortIdentity }
        guard siblings.count < RepositoryLimits.itemsPerChecklist else {
            throw RepositoryError.limitReached("每个清单最多 \(RepositoryLimits.itemsPerChecklist) 个条目")
        }
        let trimmed = try validatedName(text)
        let item = ChecklistItem(text: trimmed, sortKey: "", createdAt: now)
        context.insert(item)
        item.checklist = checklist
        place(item, at: siblings.count, among: siblings)
        checklist.updatedAt = now
        try save()
        return item.id
    }

    public func renameItem(_ id: UUID, to text: String) throws {
        let item = try itemModel(id)
        item.text = try validatedName(text)
        item.updatedAt = now
        try save()
    }

    public func toggleItem(_ id: UUID) throws {
        let item = try itemModel(id)
        item.isCompleted.toggle()
        item.updatedAt = now
        try save()
    }

    public func moveItem(_ id: UUID, to index: Int) throws {
        let item = try itemModel(id)
        let siblings = (item.checklist?.items ?? []).filter { $0.id != id }
        place(item, at: index, among: siblings)
        item.updatedAt = now
        try save()
    }

    public func deleteItem(_ id: UUID) throws {
        let item = try itemModel(id)
        context.delete(item)
        try save()
    }

    // MARK: - 评论

    @discardableResult
    public func addComment(to cardID: UUID, body: String) throws -> UUID {
        let card = try cardModel(cardID)
        let comment = Comment(body: try validatedName(body), createdAt: now)
        context.insert(comment)
        comment.card = card
        card.updatedAt = now
        try save()
        return comment.id
    }

    public func editComment(_ id: UUID, body: String) throws {
        let comment = try commentModel(id)
        comment.body = try validatedName(body)
        comment.isEdited = true
        comment.updatedAt = now
        try save()
    }

    public func deleteComment(_ id: UUID) throws {
        let comment = try commentModel(id)
        context.delete(comment)
        try save()
    }

    // MARK: - 归档与恢复

    public func restore(_ ref: ObjectRef) throws {
        switch ref.kind {
        case .space:
            let space = try spaceModel(ref.id)
            space.archivedAt = nil
            space.updatedAt = now

        case .board:
            let board = try boardModel(ref.id)
            board.archivedAt = nil
            board.updatedAt = now

        case .column:
            let column = try columnModel(ref.id)
            column.archivedAt = nil
            column.updatedAt = now

        case .label:
            let label = try labelModel(ref.id)
            label.archivedAt = nil
            label.updatedAt = now

        case .card:
            let card = try cardModel(ref.id)
            card.archivedAt = nil
            card.updatedAt = now
            // 恢复的卡片一律落到列末尾；原列已归档或不存在时，落到看板第一列的末尾。
            let target: BoardColumn?
            if let column = card.column, column.archivedAt == nil {
                target = column
            } else {
                target = (card.column?.board?.columns ?? [])
                    .filter { $0.archivedAt == nil }
                    .sorted { $0.sortIdentity < $1.sortIdentity }
                    .first
            }
            if let target {
                let siblings = (target.cards ?? []).filter { $0.id != card.id }
                card.column = target
                place(card, at: siblings.count, among: siblings)
            }
        }
        try save()
    }

    /// 清空本机所有数据：空间、看板、列、卡片、标签、清单、清单项、评论。
    ///
    /// 从依赖最深的一层往上删，免得留下没有归属的记录。模型之间的关系是 nullify，
    /// 删父节点不会带走子节点，所以每一层都要自己删。
    public func eraseAll() throws {
        for comment in try context.fetch(FetchDescriptor<Comment>()) { context.delete(comment) }
        for item in try context.fetch(FetchDescriptor<ChecklistItem>()) { context.delete(item) }
        for checklist in try context.fetch(FetchDescriptor<Checklist>()) { context.delete(checklist) }
        for card in try context.fetch(FetchDescriptor<Card>()) { context.delete(card) }
        for label in try context.fetch(FetchDescriptor<Label>()) { context.delete(label) }
        for column in try context.fetch(FetchDescriptor<BoardColumn>()) { context.delete(column) }
        for board in try context.fetch(FetchDescriptor<Board>()) { context.delete(board) }
        for space in try context.fetch(FetchDescriptor<Space>()) { context.delete(space) }
        try save()
    }

    public func referencedMedia() throws -> [ReferencedMedia] {
        var result: [ReferencedMedia] = []
        var seen = Set<String>()
        for card in try context.fetch(FetchDescriptor<Card>()) {
            if let name = card.coverImageName, seen.insert(name).inserted {
                result.append(ReferencedMedia(name: name, folder: .covers))
            }
            for name in MarkdownParser.attachmentNames(in: card.notes ?? "") where seen.insert(name).inserted {
                result.append(ReferencedMedia(name: name, folder: .attachments))
            }
        }
        for board in try context.fetch(FetchDescriptor<Board>()) {
            if let name = board.backgroundImageName, seen.insert(name).inserted {
                result.append(ReferencedMedia(name: name, folder: .backgrounds))
            }
        }
        for comment in try context.fetch(FetchDescriptor<Comment>()) {
            for name in MarkdownParser.attachmentNames(in: comment.body) where seen.insert(name).inserted {
                result.append(ReferencedMedia(name: name, folder: .attachments))
            }
        }
        return result
    }

    // MARK: - 搜索

    public func search(_ term: String, in boardID: UUID) throws -> [SearchHit] {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let board = try boardModel(boardID)
        let columns = (board.columns ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }

        var hits: [SearchHit] = []
        for column in columns {
            let cards = (column.cards ?? [])
                .filter { $0.archivedAt == nil }
                .sorted { $0.sortIdentity < $1.sortIdentity }
            for card in cards {
                if let snippet = snippet(in: card.title, matching: query) {
                    hits.append(SearchHit(cardID: card.id, title: card.title, columnName: column.name, snippet: snippet))
                    continue
                }
                // 描述存的是 Markdown 源文，匹配与片段都按渲染后的纯文本走，
                // 免得 `**` 这类记号进结果。
                //
                // 先在源文里找一遍：渲染后的纯文本是源文的子集，
                // 源文里没有的词，纯文本里也不会有。先过这一道，
                // 解析就只花在真正可能命中的卡片上。
                if card.notes.localizedStandardContains(query),
                   let snippet = snippet(in: MarkdownParser.plainText(of: card.notes), matching: query) {
                    hits.append(SearchHit(cardID: card.id, title: card.title, columnName: column.name, snippet: snippet))
                    continue
                }
                let itemText = (card.checklists ?? [])
                    .flatMap { $0.items ?? [] }
                    .map(\.text)
                    .first { $0.localizedStandardContains(query) }
                if let itemText, let snippet = snippet(in: itemText, matching: query) {
                    hits.append(SearchHit(cardID: card.id, title: card.title, columnName: column.name, snippet: snippet))
                }
            }
        }
        return hits
    }

    /// 取匹配位置前后的片段，两端按是否截断加省略号。
    private func snippet(in text: String, matching term: String) -> String? {
        guard !text.isEmpty,
              let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return nil
        }
        let start = text.index(range.lowerBound, offsetBy: -12, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 24, limitedBy: text.endIndex) ?? text.endIndex
        let body = text[start..<end].replacingOccurrences(of: "\n", with: " ")
        let leading = start > text.startIndex ? "…" : ""
        let trailing = end < text.endIndex ? "…" : ""
        return leading + body + trailing
    }

    // MARK: - 导出

    /// 导出整个空间。只含未归档的内容，规则与看板导出一致。
    public func exportSpace(_ spaceID: UUID, at date: Date) throws -> SpaceExportDocument {
        let space = try spaceModel(spaceID)
        let boards = (space.boards ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { exportBoardModel($0) }
        return SpaceExportDocument(
            exportedAt: date,
            space: ExportSpace(name: space.name, boards: boards)
        )
    }

    /// 把一个看板模型转成导出的结构。看板导出与空间导出共用这一份。
    private func exportBoardModel(_ board: Board) -> ExportBoard {
        let labels = (board.labels ?? [])
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { ExportLabel(id: $0.id, name: $0.name, colorHex: $0.colorHex) }

        let columns = (board.columns ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { column in
                ExportColumn(
                    name: column.name,
                    cards: (column.cards ?? [])
                        .filter { $0.archivedAt == nil }
                        .sorted { $0.sortIdentity < $1.sortIdentity }
                        .map { card in
                            ExportCard(
                                title: card.title,
                                notes: card.notes,
                                dueDate: card.dueDate,
                                isCompleted: card.isCompleted,
                                coverImageName: card.coverImageName,
                                coverAspect: card.coverAspect?.rawValue,
                                labelIDs: visibleLabels(of: card).map(\.id),
                                checklists: (card.checklists ?? [])
                                    .sorted { $0.sortIdentity < $1.sortIdentity }
                                    .map { checklist in
                                        ExportChecklist(
                                            title: checklist.title,
                                            items: (checklist.items ?? [])
                                                .sorted { $0.sortIdentity < $1.sortIdentity }
                                                .map { ExportItem(text: $0.text, isCompleted: $0.isCompleted) }
                                        )
                                    },
                                comments: (card.comments ?? [])
                                    .sorted { $0.createdAt < $1.createdAt }
                                    .map { ExportComment(body: $0.body, isEdited: $0.isEdited, createdAt: $0.createdAt, updatedAt: $0.updatedAt) }
                            )
                        }
                )
            }

        return ExportBoard(
            name: board.name,
            background: ExportBackground(
                kind: board.background.kind.rawValue,
                colorHex: board.background.colorHex,
                gradientID: board.background.gradientID,
                imageName: board.background.imageName
            ),
            isStarred: board.isStarred,
            lastOpenedAt: board.lastOpenedAt,
            labels: labels,
            columns: columns
        )
    }

    public func exportBoard(_ boardID: UUID, at date: Date) throws -> Data {
        try BoardExporter.encode(exportDocument(for: try boardModel(boardID), at: date))
    }

    /// 单独拿出来：备份要导出已归档的看板，不能走只收 id 的那条路（那条会找
    /// 不到已归档的看板）。
    private func exportDocument(for board: Board, at date: Date) -> BoardExportDocument {
        let labels = (board.labels ?? [])
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { ExportLabel(id: $0.id, name: $0.name, colorHex: $0.colorHex) }

        let columns = (board.columns ?? [])
            .filter { $0.archivedAt == nil }
            .sorted { $0.sortIdentity < $1.sortIdentity }
            .map { column in
                ExportColumn(
                    name: column.name,
                    cards: (column.cards ?? [])
                        .filter { $0.archivedAt == nil }
                        .sorted { $0.sortIdentity < $1.sortIdentity }
                        .map { card in
                            ExportCard(
                                title: card.title,
                                notes: card.notes,
                                dueDate: card.dueDate,
                                isCompleted: card.isCompleted,
                                coverImageName: card.coverImageName,
                                coverAspect: card.coverAspect?.rawValue,
                                labelIDs: visibleLabels(of: card).map(\.id),
                                checklists: (card.checklists ?? [])
                                    .sorted { $0.sortIdentity < $1.sortIdentity }
                                    .map { checklist in
                                        ExportChecklist(
                                            title: checklist.title,
                                            items: (checklist.items ?? [])
                                                .sorted { $0.sortIdentity < $1.sortIdentity }
                                                .map { ExportItem(text: $0.text, isCompleted: $0.isCompleted) }
                                        )
                                    },
                                comments: (card.comments ?? [])
                                    .sorted { $0.createdAt < $1.createdAt }
                                    .map { ExportComment(body: $0.body, isEdited: $0.isEdited, createdAt: $0.createdAt, updatedAt: $0.updatedAt) }
                            )
                        }
                )
            }

        let document = BoardExportDocument(
            schemaVersion: BoardExporter.schemaVersion,
            exportedAt: date,
            board: ExportBoard(
                name: board.name,
                background: ExportBackground(
                    kind: board.background.kind.rawValue,
                    colorHex: board.background.colorHex,
                    gradientID: board.background.gradientID,
                    imageName: board.background.imageName
                ),
                isStarred: board.isStarred,
                lastOpenedAt: board.lastOpenedAt,
                labels: labels,
                columns: columns
            )
        )
        return document
    }

    // MARK: - 待上传清单

    /// 待上传清单里的一行名字。对象已经不在了就返回 `nil`，由界面换一句说明。
    public func syncDisplayTitle(for kind: SyncObjectKind, id: UUID) -> String? {
        switch kind {
        case .space:
            return lookup(FetchDescriptor<Space>(predicate: #Predicate { $0.id == id }))?.name
        case .board:
            return lookup(FetchDescriptor<Board>(predicate: #Predicate { $0.id == id }))?.name
        case .column:
            return lookup(FetchDescriptor<BoardColumn>(predicate: #Predicate { $0.id == id }))?.name
        case .card:
            return lookup(FetchDescriptor<Card>(predicate: #Predicate { $0.id == id }))?.title
        case .label:
            return lookup(FetchDescriptor<Label>(predicate: #Predicate { $0.id == id }))?.name
        case .checklist:
            return lookup(FetchDescriptor<Checklist>(predicate: #Predicate { $0.id == id }))?.title
        case .checklistItem:
            return lookup(FetchDescriptor<ChecklistItem>(predicate: #Predicate { $0.id == id }))?.text
        case .comment:
            guard let body = lookup(FetchDescriptor<Comment>(predicate: #Predicate { $0.id == id }))?.body else {
                return nil
            }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "（空白评论）" : String(trimmed.prefix(20))
        }
    }

    /// 只取一条。_per-kind 的 `FetchDescriptor` 由调用方给好，泛型这里不碰具体字段。
    private func lookup<Model: PersistentModel>(_ descriptor: FetchDescriptor<Model>) -> Model? {
        var descriptor = descriptor
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// 备份用：所有空间下所有看板的导出结果，已归档的一并带上。
    public func backupDocuments(at date: Date) throws -> [BoardExportDocument] {
        var documents: [BoardExportDocument] = []
        for space in try context.fetch(FetchDescriptor<Space>()).sorted(by: { $0.sortIdentity < $1.sortIdentity }) {
            for board in (space.boards ?? []).sorted(by: { $0.sortIdentity < $1.sortIdentity }) {
                documents.append(exportDocument(for: board, at: date))
            }
        }
        return documents
    }
}
