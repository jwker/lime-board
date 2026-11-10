import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 看板页：背景 + 列布局。紧凑环境按列翻页，iPad 按宽度推导列数。
struct BoardScreen: View {
    let boardID: UUID

    @Environment(AppModel.self) private var model
    @State private var board: BoardSummary?
    @State private var columns: [ColumnSummary] = []
    @State private var cardsByColumn: [UUID: [CardSummary]] = [:]

    var body: some View {
        Group {
            if let board {
                BoardBackgroundView(background: board.background) {
                    content
                }
            } else {
                EmptyStateView(title: "看板不存在", message: "它可能已被归档。")
            }
        }
        .navigationTitle(board?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task { reload() }
    }

    @ViewBuilder
    private var content: some View {
        if columns.isEmpty {
            EmptyStateView(
                title: "还没有列",
                message: "建一列，往里面放卡片。",
                actionTitle: "新建列"
            ) {
                createColumn()
            }
        } else {
            BoardColumnsView(
                columns: columns,
                cards: { cardsByColumn[$0] ?? [] },
                onOpenCard: { _ in },
                onAddCard: { columnID in addCard(to: columnID) },
                onMoveCard: { request in
                    guard let repository = model.repository else { return }
                    try? request.apply(to: repository)
                    reload()
                },
                onAddColumn: { createColumn() },
                onArchiveColumn: { columnID in archiveColumn(columnID) }
            )
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("新建列", systemImage: "plus") { createColumn() }
                Button("新建看板说明", systemImage: "info.circle") {}
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func reload() {
        guard let repository = model.repository else { return }
        board = try? repository.board(boardID)
        columns = (try? repository.columns(in: boardID)) ?? []
        var map: [UUID: [CardSummary]] = [:]
        for column in columns {
            map[column.id] = (try? repository.cards(inColumn: column.id)) ?? []
        }
        cardsByColumn = map
    }

    private func createColumn() {
        guard let repository = model.repository else { return }
        _ = try? repository.createColumn(name: "新列", in: boardID)
        reload()
    }

    private func addCard(to columnID: UUID) {
        guard let repository = model.repository else { return }
        _ = try? repository.createCard(title: "新卡片", in: columnID)
        reload()
    }

    private func archiveColumn(_ columnID: UUID) {
        guard let repository = model.repository else { return }
        try? repository.archiveColumn(columnID)
        reload()
    }
}
