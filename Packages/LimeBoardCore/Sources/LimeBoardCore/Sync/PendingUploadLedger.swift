import Foundation
import Observation
import SwiftData

/// 待上传账本里记的对象类型。八个模型各一个取值。
///
/// 与归档列表用的 `ObjectKind` 不是一回事：那个只覆盖可归档的五种对象，
/// 这个要覆盖会被导出的全部记录，所以清单、清单条目与评论也在里面。
/// 两个枚举各自服务一处，不互相转换。
public nonisolated enum SyncObjectKind: String, Codable, CaseIterable, Sendable {
    case space
    case board
    case column
    case card
    case label
    case checklist
    case checklistItem
    case comment

    /// 界面上显示的中文。与 `GLOSSARY.md` 的用词一致。
    public var displayText: String {
        switch self {
        case .space: "空间"
        case .board: "看板"
        case .column: "列"
        case .card: "卡片"
        case .label: "标签"
        case .checklist: "清单"
        case .checklistItem: "清单条目"
        case .comment: "评论"
        }
    }
}

/// 一次本机保存里被改动的一个对象。
public nonisolated struct SyncChange: Equatable, Sendable {
    public var kind: SyncObjectKind
    public var id: UUID
    public var changedAt: Date
    /// 这次改动的形式是删除。
    public var isDeletion: Bool

    public init(kind: SyncObjectKind, id: UUID, changedAt: Date, isDeletion: Bool = false) {
        self.kind = kind
        self.id = id
        self.changedAt = changedAt
        self.isDeletion = isDeletion
    }

    /// 同一个对象只占账本里的一条。
    public var identity: String { "\(kind.rawValue):\(id.uuidString)" }
}

/// 账本里的一条：某个对象还没被一次成功的导出带上去。
public nonisolated struct PendingUploadEntry: Codable, Equatable, Sendable, Identifiable {
    public var kind: SyncObjectKind
    public var id: UUID
    public var changedAt: Date
    public var isDeletion: Bool

    public init(kind: SyncObjectKind, id: UUID, changedAt: Date, isDeletion: Bool) {
        self.kind = kind
        self.id = id
        self.changedAt = changedAt
        self.isDeletion = isDeletion
    }

    public var identity: String { "\(kind.rawValue):\(id.uuidString)" }
}

/// 待上传清单里给界面看的一行。
///
/// 账本只记 ID，名字在显示时现查：改名之后清单跟着变，对象删掉之后也不会
/// 显示出过期的旧名字。
public nonisolated struct PendingUploadItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: SyncObjectKind
    /// 对象现在的名字。对象已经不在了就是一句说明。
    public var title: String
    public var changedAt: Date
    public var isDeletion: Bool

    public init(id: String, kind: SyncObjectKind, title: String, changedAt: Date, isDeletion: Bool) {
        self.id = id
        self.kind = kind
        self.title = title
        self.changedAt = changedAt
        self.isDeletion = isDeletion
    }

    /// 清单里的一行文字，例如「卡片 · 买牛奶」。
    public var displayText: String { "\(kind.displayText) · \(title)" }
}

/// 待上传账本：逐个记着哪些本机对象还没被成功导出过。
///
/// `pending` 原来只是一个布尔量：本机一写就置位，下一次事件就抹掉，既看不到
/// 具体是哪些对象，也留不住失败原因。这里改成逐条记账——仓储每次保存把改动的
/// 对象交进来，导出事件成功时按事件的起点时间结账。起点时间之前落盘的改动
/// 一定在那次导出的快照里；之后的留到下一次导出，不会提前清掉。
///
/// 账本只影响「看得见多少」，不影响数据本身。文件写不进去最坏是清单不准，
/// 不会让本机数据少一条。
@MainActor
@Observable
public final class PendingUploadLedger {
    public private(set) var entries: [PendingUploadEntry] = []
    /// 账本文件的位置。`local` 配置不连 CloudKit，账本只放在内存里。
    public let url: URL?

    public init(url: URL?) {
        self.url = url
        entries = url.map(Self.load(from:)) ?? []
    }

    /// 待上传的对象个数。
    public var count: Int { entries.count }

    public nonisolated static func url(for profile: SyncProfile, in base: URL) -> URL? {
        guard let name = profile.pendingFileName else { return nil }
        return base.appending(path: name, directoryHint: .notDirectory)
    }

    public nonisolated static func url(for profile: SyncProfile, fileManager: FileManager = .default) -> URL? {
        guard let base = try? AppStorage.applicationSupport(fileManager: fileManager) else { return nil }
        return url(for: profile, in: base)
    }

    /// 记下这次保存改动的对象。同一个对象重复出现时只留最后一条。
    public func record(_ changes: [SyncChange]) {
        guard !changes.isEmpty else { return }
        var index = Dictionary(uniqueKeysWithValues: entries.map { ($0.identity, $0) })
        for change in changes {
            index[change.identity] = PendingUploadEntry(
                kind: change.kind,
                id: change.id,
                changedAt: change.changedAt,
                isDeletion: change.isDeletion
            )
        }
        entries = index.values.sorted { $0.changedAt < $1.changedAt }
        persist()
    }

    /// 一次成功的导出之后结账：`cutoff` 之前落盘的改动已经上去了。
    public func prune(uploadedBefore cutoff: Date) {
        let kept = entries.filter { $0.changedAt >= cutoff }
        guard kept.count != entries.count else { return }
        entries = kept
        persist()
    }

    /// 清空账本。换账号、清空本机数据之后调用：那些改动已经不存在了。
    public func clear() {
        entries = []
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func persist() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            // 用默认的日期编码（Double，参考日起的秒数）：`.iso8601` 会把时间截到
            // 整秒，结账时按「改动时间」与「导出起点」比较，截断会把先后搞反。
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            // 写不进去只让清单不准，本机数据不受影响，所以不抛给调用方。
        }
    }

    private static func load(from url: URL) -> [PendingUploadEntry] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([PendingUploadEntry].self, from: data) else {
            return []
        }
        return entries.sorted { $0.changedAt < $1.changedAt }
    }
}

extension SyncChange {
    /// 从 SwiftData 模型取类型与 ID。八个模型之外的对象返回 `nil`。
    ///
    /// 不对外暴露：模型类型在核心包内部，界面上拿到的只有 `SyncChange`。
    nonisolated init?(model: any PersistentModel, changedAt: Date, isDeletion: Bool) {
        switch model {
        case let value as Space:
            kind = .space
            id = value.id
        case let value as Board:
            kind = .board
            id = value.id
        case let value as BoardColumn:
            kind = .column
            id = value.id
        case let value as Card:
            kind = .card
            id = value.id
        case let value as Label:
            kind = .label
            id = value.id
        case let value as Checklist:
            kind = .checklist
            id = value.id
        case let value as ChecklistItem:
            kind = .checklistItem
            id = value.id
        case let value as Comment:
            kind = .comment
            id = value.id
        default:
            return nil
        }
        self.changedAt = changedAt
        self.isDeletion = isDeletion
    }
}
