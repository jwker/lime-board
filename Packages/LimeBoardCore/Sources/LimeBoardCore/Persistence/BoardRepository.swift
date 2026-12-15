import Foundation

// MARK: - 错误

public nonisolated enum RepositoryError: Error, Equatable, LocalizedError {
    case notFound(String)
    case emptyName
    case limitReached(String)
    /// 数据库写盘失败。界面只说「保存失败」，底层原因写日志。
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case let .notFound(what): "找不到\(what)"
        case .emptyName: "名称不能为空"
        case let .limitReached(message): message
        case .saveFailed: "保存失败，数据仍是改动前的状态"
        }
    }
}

// MARK: - 上限

/// 与需求文档第 7、8 节一致的额度。超出时仓储抛错，界面负责提示。
public nonisolated enum RepositoryLimits {
    static let labelsPerBoard = 30
    static let labelsPerCard = 6
    static let checklistsPerCard = 10
    static let itemsPerChecklist = 100
    static let visibleLabelBars = 3
}

// MARK: - 对象引用

public nonisolated enum ObjectKind: String, Codable, Sendable, CaseIterable {
    case space
    case board
    case column
    case card
    case label
}

/// 归档对象的最小引用，用于恢复。
public nonisolated struct ObjectRef: Hashable, Sendable {
    public var kind: ObjectKind
    public var id: UUID

    public init(_ kind: ObjectKind, _ id: UUID) {
        self.kind = kind
        self.id = id
    }
}

// MARK: - 拖拽结果

/// 一次跨列拖拽产生的结果，同时是撤销所需的全部信息。
public nonisolated struct CardMove: Hashable, Sendable {
    public var cardID: UUID
    public var sourceColumnID: UUID?
    public var sourceIndex: Int
    public var destinationColumnID: UUID?
    public var destinationIndex: Int
}

// MARK: - 快照

public nonisolated struct SpaceSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var archivedAt: Date?
    public var boardCount: Int
}

public nonisolated struct BoardSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var spaceID: UUID?
    public var name: String
    public var background: BoardBackground
    public var isStarred: Bool
    public var lastOpenedAt: Date?
    public var archivedAt: Date?
    public var columnCount: Int
    public var cardCount: Int
}

public nonisolated struct ColumnSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var boardID: UUID?
    public var name: String
    public var cardCount: Int
    public var archivedAt: Date?
}

public nonisolated struct LabelSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String
    public var archivedAt: Date?
}

/// 卡片列表态的展示数据。只包含列表需要渲染的字段，不含描述与清单明细。
public nonisolated struct CardSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var columnID: UUID?
    public var title: String
    public var coverImageName: String?
    public var coverAspect: CoverAspect?
    public var dueDate: Date?
    public var isCompleted: Bool
    /// 卡片正面显示的标签颜色，最多 `RepositoryLimits.visibleLabelBars` 个。
    public var labelColors: [String]
    public var labelCount: Int
    public var checklistDone: Int
    public var checklistTotal: Int
    public var commentCount: Int
    public var archivedAt: Date?
}

public nonisolated struct ChecklistItemSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var isCompleted: Bool
}

public nonisolated struct ChecklistSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var items: [ChecklistItemSummary]

    public var done: Int { items.filter(\.isCompleted).count }
}

public nonisolated struct CommentSummary: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var body: String
    public var isEdited: Bool
    public var createdAt: Date
    public var updatedAt: Date
}

public nonisolated struct CardDetail: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var columnID: UUID?
    public var columnName: String
    public var boardID: UUID?
    public var boardName: String
    public var title: String
    public var notes: String
    public var coverImageName: String?
    public var coverAspect: CoverAspect?
    public var dueDate: Date?
    public var isCompleted: Bool
    public var labels: [LabelSummary]
    public var checklists: [ChecklistSummary]
    public var comments: [CommentSummary]
    public var archivedAt: Date?
}

public nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    public var cardID: UUID
    public var title: String
    public var columnName: String
    public var snippet: String

    public var id: UUID { cardID }
}

// MARK: - 仓储接口

/// 视图只通过这个接口读写数据，不直接持有 `ModelContext`。
/// 所有写操作在主线程SYNC执行，耗时实现在内部切后台。
@MainActor
public protocol BoardRepository: AnyObject {

    // 空间
    @discardableResult func createSpace(name: String) throws -> UUID
    func renameSpace(_ id: UUID, to name: String) throws
    func moveSpace(_ id: UUID, to index: Int) throws
    func archiveSpace(_ id: UUID) throws

    // 看板
    @discardableResult func createBoard(name: String, in spaceID: UUID, background: BoardBackground) throws -> UUID
    func renameBoard(_ id: UUID, to name: String) throws
    func moveBoard(_ id: UUID, to index: Int) throws
    func setBackground(_ background: BoardBackground, for boardID: UUID) throws
    func toggleStar(_ boardID: UUID) throws
    /// 直接写「最近打开」时间。导入时用它还原被导入看板的位置。
    ///
    /// 没有「打开看板」那一个动作：打开是读，不能在读路径里写库。
    /// 「最近查看」分区取消之后界面不再读这个字段，理由见 ADR-0018。
    func setLastOpened(_ date: Date?, for boardID: UUID) throws
    func archiveBoard(_ id: UUID) throws

    // 列
    @discardableResult func createColumn(name: String, in boardID: UUID) throws -> UUID
    func renameColumn(_ id: UUID, to name: String) throws
    func moveColumn(_ id: UUID, to index: Int) throws
    func archiveColumn(_ id: UUID) throws

    // 卡片
    @discardableResult func createCard(title: String, in columnID: UUID) throws -> UUID
    func setTitle(_ title: String, of cardID: UUID) throws
    func setNotes(_ notes: String, of cardID: UUID) throws
    func setDueDate(_ date: Date?, of cardID: UUID) throws
    func toggleCompleted(_ cardID: UUID) throws
    func setCover(_ imageName: String?, aspect: CoverAspect?, of cardID: UUID) throws
    /// 跨列拖动。返回值同时是撤销所需的原位置信息。
    @discardableResult func moveCard(_ cardID: UUID, to columnID: UUID, at index: Int) throws -> CardMove
    func archiveCard(_ id: UUID) throws

    // 标签
    @discardableResult func createLabel(in boardID: UUID, colorHex: String, name: String) throws -> UUID
    func updateLabel(_ id: UUID, colorHex: String, name: String) throws
    func toggleLabel(_ labelID: UUID, on cardID: UUID) throws
    func moveLabel(_ id: UUID, to index: Int) throws
    func archiveLabel(_ id: UUID) throws

    // 清单
    @discardableResult func createChecklist(in cardID: UUID, title: String) throws -> UUID
    func renameChecklist(_ id: UUID, to title: String) throws
    func deleteChecklist(_ id: UUID) throws
    @discardableResult func addItem(to checklistID: UUID, text: String) throws -> UUID
    func renameItem(_ id: UUID, to text: String) throws
    func toggleItem(_ id: UUID) throws
    func moveItem(_ id: UUID, to index: Int) throws
    func deleteItem(_ id: UUID) throws

    // 评论
    @discardableResult func addComment(to cardID: UUID, body: String) throws -> UUID
    func editComment(_ id: UUID, body: String) throws
    func deleteComment(_ id: UUID) throws

    // 归档与恢复
    func restore(_ ref: ObjectRef) throws

    /// 清空本机所有数据：空间、看板、列、卡片、标签、清单、清单项、评论。
    ///
    /// 给「清空本机数据」用。云端不动——同步开着时这些删除会照常同步上去，
    /// 调用方要自己决定是不是先关掉同步。
    func eraseAll() throws

    // 读
    func spaceList() throws -> [SpaceSummary]
    func archivedSpaces() throws -> [SpaceSummary]
    func boards(in spaceID: UUID) throws -> [BoardSummary]
    func archivedBoards(in spaceID: UUID) throws -> [BoardSummary]
    func board(_ id: UUID) throws -> BoardSummary?
    func columns(in boardID: UUID) throws -> [ColumnSummary]
    func archivedColumns(in boardID: UUID) throws -> [ColumnSummary]
    /// 按 id 读一列，含已归档的列。撤销拖拽前要确认原列还在、没被归档。
    func column(_ id: UUID) throws -> ColumnSummary?
    func cards(inColumn columnID: UUID) throws -> [CardSummary]
    func archivedCards(in boardID: UUID) throws -> [CardSummary]
    func cardDetail(_ cardID: UUID) throws -> CardDetail?
    func labelList(in boardID: UUID) throws -> [LabelSummary]
    func archivedLabels(in boardID: UUID) throws -> [LabelSummary]
    func search(_ term: String, in boardID: UUID) throws -> [SearchHit]

    // 导出
    func exportBoard(_ boardID: UUID, at date: Date) throws -> Data

    /// 备份用：所有空间（含已归档）下所有看板（含已归档）的导出结果。
    ///
    /// 与 `exportBoard` 的区别就是不筛归档：备份的目的是把本机的东西都留下，
    /// 已归档的也是用户的数据。
    func backupDocuments(at date: Date) throws -> [BoardExportDocument]

    // 图片
    /// 数据库里被引用的图片：卡片封面、看板背景的原图，以及描述与评论里引用的附件。
    /// 待传集合与孤儿清理都按这个算。
    func referencedMedia() throws -> [ReferencedMedia]
}

/// 数据库里被引用的一张图片。文件名是内容哈希，同一张图重复引用不占两份空间。
public nonisolated struct ReferencedMedia: Hashable, Sendable {
    public var name: String
    /// 文件在哪个目录。同一张图既是封面又是背景时两个目录都有，这里给一个读得到的。
    public var folder: ImageStore.Folder

    public init(name: String, folder: ImageStore.Folder) {
        self.name = name
        self.folder = folder
    }
}
