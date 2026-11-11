import LimeBoardCore
import SwiftUI

/// 归档列表的数据：按空间分组，组内再分看板、列、卡片、标签四类。
@MainActor
@Observable
public final class ArchiveModel {
    public struct Group: Identifiable {
        public var id: UUID
        public var spaceName: String
        public var boards: [BoardSummary]
        public var columns: [ColumnSummary]
        public var cards: [CardSummary]
        public var labels: [LabelSummary]

        public var isEmpty: Bool {
            boards.isEmpty && columns.isEmpty && cards.isEmpty && labels.isEmpty
        }

        public var total: Int {
            boards.count + columns.count + cards.count + labels.count
        }
    }

    private let repository: SwiftDataBoardRepository
    public private(set) var groups: [Group] = []

    public init(repository: SwiftDataBoardRepository) {
        self.repository = repository
        reload()
    }

    public var total: Int { groups.reduce(0) { $0 + $1.total } }

    public func reload() {
        var result: [Group] = []
        for space in (try? repository.spaceList()) ?? [] {
            var group = Group(
                id: space.id,
                spaceName: space.name,
                boards: (try? repository.archivedBoards(in: space.id)) ?? [],
                columns: [],
                cards: [],
                labels: []
            )
            // 列、卡片、标签挂在看板下，所以要把归档与未归档的看板都走一遍。
            let boards = ((try? repository.boards(in: space.id)) ?? [])
                + ((try? repository.archivedBoards(in: space.id)) ?? [])
            for board in group.boards {
                group.columns += (try? repository.archivedColumns(in: board.id)) ?? []
                group.cards += (try? repository.archivedCards(in: board.id)) ?? []
                group.labels += (try? repository.archivedLabels(in: board.id)) ?? []
            }
            for board in boards where !group.boards.contains(where: { $0.id == board.id }) {
                group.columns += (try? repository.archivedColumns(in: board.id)) ?? []
                group.cards += (try? repository.archivedCards(in: board.id)) ?? []
                group.labels += (try? repository.archivedLabels(in: board.id)) ?? []
            }
            if !group.isEmpty { result.append(group) }
        }
        groups = result
    }

    public func restore(board id: UUID) { restore(.init(.board, id)) }
    public func restore(column id: UUID) { restore(.init(.column, id)) }
    public func restore(card id: UUID) { restore(.init(.card, id)) }
    public func restore(label id: UUID) { restore(.init(.label, id)) }

    private func restore(_ ref: ObjectRef) {
        try? repository.restore(ref)
        reload()
    }
}

/// 归档列表界面。入口在首页菜单里，恢复后自动刷新。
public struct ArchiveView: View {
    @Bindable private var model: ArchiveModel
    @Environment(\.dismiss) private var dismiss
    private let onRestored: () -> Void

    public init(model: ArchiveModel, onRestored: @escaping () -> Void = {}) {
        self.model = model
        self.onRestored = onRestored
    }

    public var body: some View {
        NavigationStack {
            Group {
                if model.groups.isEmpty {
                    EmptyStateView(title: "没有归档", message: "归档的看板、列、卡片和标签会出现在这里。")
                } else {
                    List {
                        ForEach(model.groups) { group in
                            Section(group.spaceName) {
                                if !group.boards.isEmpty {
                                    rows(title: "看板", items: group.boards.map { ($0.id, $0.name, "\($0.cardCount) 张卡片") },
                                         restore: model.restore(board:))
                                }
                                if !group.columns.isEmpty {
                                    rows(title: "列", items: group.columns.map { ($0.id, $0.name, "\($0.cardCount) 张卡片") },
                                         restore: model.restore(column:))
                                }
                                if !group.cards.isEmpty {
                                    rows(title: "卡片", items: group.cards.map { ($0.id, $0.title, "") },
                                         restore: model.restore(card:))
                                }
                                if !group.labels.isEmpty {
                                    rows(title: "标签", items: group.labels.map { ($0.id, $0.name.isEmpty ? "未命名标签" : $0.name, "") },
                                         restore: model.restore(label:))
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("archive-list")
                }
            }
            .navigationTitle("归档")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func rows(
        title: String,
        items: [(UUID, String, String)],
        restore: @escaping (UUID) -> Void
    ) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
        ForEach(items, id: \.0) { id, name, detail in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if !detail.isEmpty {
                        Text(detail).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("恢复") {
                    restore(id)
                    onRestored()
                }
                .font(.footnote)
                .accessibilityIdentifier("restore-\(name)")
            }
        }
    }
}
