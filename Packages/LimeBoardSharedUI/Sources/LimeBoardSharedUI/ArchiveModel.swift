import LimeBoardCore
import SwiftUI

/// 归档列表的数据：按空间分组，组内再分看板、列、卡片、标签四类。
@MainActor
@Observable
public final class ArchiveModel {
    public struct Group: Identifiable {
        public var id: UUID
        public var spaceName: String
        /// 这个空间本身已归档。分组标题要标出来，免得和「空间」组里的同名项混淆。
        public var isArchived: Bool
        public var boards: [BoardSummary]
        public var columns: [ColumnSummary]
        public var cards: [CardSummary]
        public var labels: [LabelSummary]

        init(
            id: UUID,
            spaceName: String,
            isArchived: Bool = false,
            boards: [BoardSummary] = [],
            columns: [ColumnSummary] = [],
            cards: [CardSummary] = [],
            labels: [LabelSummary] = []
        ) {
            self.id = id
            self.spaceName = spaceName
            self.isArchived = isArchived
            self.boards = boards
            self.columns = columns
            self.cards = cards
            self.labels = labels
        }

        public var isEmpty: Bool {
            boards.isEmpty && columns.isEmpty && cards.isEmpty && labels.isEmpty
        }

        public var total: Int {
            boards.count + columns.count + cards.count + labels.count
        }
    }

    private let repository: SwiftDataBoardRepository
    private let onError: (Error) -> Void
    public private(set) var groups: [Group] = []
    /// 已归档的空间本身。它们不在首页上，只在这里恢复。
    public private(set) var archivedSpaces: [SpaceSummary] = []

    public init(repository: SwiftDataBoardRepository, onError: ((Error) -> Void)? = nil) {
        self.repository = repository
        self.onError = onError ?? { _ in }
        reload()
    }

    public var total: Int { groups.reduce(0) { $0 + $1.total } }

    public func reload() {
        do {
            var result: [Group] = []
            let spaces = try repository.spaceList()
            let archived = try repository.archivedSpaces()

            for space in spaces + archived {
                var group = Group(
                    id: space.id,
                    spaceName: space.name,
                    isArchived: space.archivedAt != nil
                )
                // 列、卡片、标签挂在看板下，所以要把归档与未归档的看板都走一遍。
                let boards = try repository.boards(in: space.id)
                    + repository.archivedBoards(in: space.id)
                group.boards = boards.filter { $0.archivedAt != nil }
                for board in boards {
                    group.columns += try repository.archivedColumns(in: board.id)
                    group.cards += try repository.archivedCards(in: board.id)
                    group.labels += try repository.archivedLabels(in: board.id)
                }
                if !group.isEmpty { result.append(group) }
            }
            archivedSpaces = archived
            groups = result
        } catch {
            // 读失败保留上一份列表，不清空页面。
            onError(error)
        }
    }

    @discardableResult
    public func restore(space id: UUID) -> Bool { restore(.init(.space, id)) }
    @discardableResult
    public func restore(board id: UUID) -> Bool { restore(.init(.board, id)) }
    @discardableResult
    public func restore(column id: UUID) -> Bool { restore(.init(.column, id)) }
    @discardableResult
    public func restore(card id: UUID) -> Bool { restore(.init(.card, id)) }
    @discardableResult
    public func restore(label id: UUID) -> Bool { restore(.init(.label, id)) }

    /// 恢复一个对象。只恢复这一个：空间归档不连带恢复它下面归档的看板、列、卡片。
    private func restore(_ ref: ObjectRef) -> Bool {
        do {
            try repository.restore(ref)
        } catch {
            onError(error)
            return false
        }
        reload()
        return true
    }
}

/// 归档时间的文案。刚刚归档的说「刚刚」，再往前用相对时间。
enum ArchiveTimeFormat {
    static let locale = Locale(identifier: "zh_Hans_CN")

    static func text(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 60 { return "刚刚" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// 归档列表界面。入口在首页菜单里，恢复后自动刷新。
public struct ArchiveView: View {
    /// 归档列表里的一条记录。所在位置由分组标题承担，行里只放名称、细节与归档时间。
    private struct Item: Identifiable {
        var id: UUID
        var name: String
        var detail: String
        var archivedAt: Date?
    }

    @Bindable private var model: ArchiveModel
    @Environment(\.dismiss) private var dismiss
    private let onRestored: () -> Void

    public init(model: ArchiveModel, onRestored: @escaping () -> Void = {}) {
        self.model = model
        self.onRestored = onRestored
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle("归档")
                .sheetCloseButton("完成") { dismiss() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.groups.isEmpty && model.archivedSpaces.isEmpty {
            EmptyStateView(title: "没有归档", message: "归档的空间、看板、列、卡片和标签会出现在这里。")
        } else {
            List {
                if !model.archivedSpaces.isEmpty {
                    Section("空间") {
                        ForEach(model.archivedSpaces) { space in
                            row(
                                Item(
                                    id: space.id,
                                    name: space.name,
                                    detail: "",
                                    archivedAt: space.archivedAt
                                )
                            ) {
                                if model.restore(space: space.id) {
                                    onRestored()
                                }
                            }
                        }
                    }
                }
                ForEach(model.groups) { group in
                    Section(group.isArchived ? "\(group.spaceName)（已归档）" : group.spaceName) {
                        if !group.boards.isEmpty {
                            rows(title: "看板", items: group.boards.map {
                                Item(id: $0.id, name: $0.name, detail: "\($0.cardCount) 张卡片", archivedAt: $0.archivedAt)
                            }, restore: model.restore(board:))
                        }
                        if !group.columns.isEmpty {
                            rows(title: "列", items: group.columns.map {
                                Item(id: $0.id, name: $0.name, detail: "\($0.cardCount) 张卡片", archivedAt: $0.archivedAt)
                            }, restore: model.restore(column:))
                        }
                        if !group.cards.isEmpty {
                            rows(title: "卡片", items: group.cards.map {
                                Item(id: $0.id, name: $0.title, detail: "", archivedAt: $0.archivedAt)
                            }, restore: model.restore(card:))
                        }
                        if !group.labels.isEmpty {
                            rows(title: "标签", items: group.labels.map {
                                Item(id: $0.id, name: $0.name.isEmpty ? "未命名标签" : $0.name, detail: "", archivedAt: $0.archivedAt)
                            }, restore: model.restore(label:))
                        }
                    }
                }
            }
            .accessibilityIdentifier("archive-list")
        }
    }

    @ViewBuilder
    private func rows(
        title: String,
        items: [Item],
        restore: @escaping (UUID) -> Bool
    ) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
        ForEach(items) { item in
            row(item) {
                if restore(item.id) {
                    onRestored()
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: Item, restore: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                if !item.detail.isEmpty || item.archivedAt != nil {
                    HStack(spacing: 4) {
                        if !item.detail.isEmpty {
                            Text(item.detail)
                        }
                        if item.archivedAt != nil {
                            if !item.detail.isEmpty {
                                Text("·")
                            }
                            Text(ArchiveTimeFormat.text(item.archivedAt!))
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("恢复", action: restore)
                .font(.footnote)
                .accessibilityIdentifier("restore-\(item.name)")
        }
    }
}
