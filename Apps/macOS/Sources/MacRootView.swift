import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 主窗口：侧边栏（空间与看板）+ 详情（看板页）。
struct MacRootView: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedBoardID) {
                ForEach(model.spaces) { space in
                    Section(space.name) {
                        ForEach(model.boardsBySpace[space.id] ?? []) { board in
                            Label(board.name, systemImage: board.isStarred ? "star.fill" : "square.grid.2x2")
                                .tag(board.id)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            .onChange(of: model.selectedSpaceID) { _, newValue in
                _ = newValue
            }
        } detail: {
            if let boardID = model.selectedBoardID, let board = model.currentBoard, board.id == boardID {
                MacBoardScreen()
            } else if let message = model.failureMessage {
                EmptyStateView(title: "无法打开数据", message: message)
            } else {
                EmptyStateView(title: "选择一个看板", message: "从左侧选一个看板，或用 ⌘N 新建一个。")
            }
        }
    }
}

/// 看板页：背景与列布局。列数由窗口宽度推导，没有紧凑/展开两态。
struct MacBoardScreen: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        Group {
            if let board = model.currentBoard {
                BoardBackgroundView(background: board.background) {
                    if model.columns.isEmpty {
                        EmptyStateView(
                            title: "还没有列",
                            message: "用菜单里的「新建列」开始。"
                        )
                    } else {
                        BoardColumnsView(
                            columns: model.columns,
                            cards: { model.cardsByColumn[$0] ?? [] },
                            onOpenCard: { _ in },
                            onAddCard: { columnID in
                                if let repository = model.repository {
                                    _ = try? repository.createCard(title: "新卡片", in: columnID)
                                    model.reloadBoard()
                                }
                            },
                            onMoveCard: { request in
                                guard let repository = model.repository else { return }
                                try? request.apply(to: repository)
                                model.reloadBoard()
                            },
                            onAddColumn: {
                                if let repository = model.repository {
                                    _ = try? repository.createColumn(name: "新列", in: board.id)
                                    model.reloadBoard()
                                }
                            },
                            onArchiveColumn: { columnID in
                                if let repository = model.repository {
                                    try? repository.archiveColumn(columnID)
                                    model.reloadBoard()
                                }
                            }
                        )
                    }
                }
                .navigationTitle(board.name)
            } else {
                EmptyStateView(title: "选择一个看板", message: "从左侧选一个看板。")
            }
        }
    }
}
