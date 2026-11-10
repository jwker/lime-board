import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// iPhone 与 iPad 的首页：按空间分组列出看板。
/// 三组分区（加星标 / 最近查看 / 按空间分组）留给后续迭代，这里先打通数据链路。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var spaces: [SpaceSummary] = []
    @State private var boards: [UUID: [BoardSummary]] = [:]
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let repository = model.repository {
                    content(repository: repository)
                } else {
                    failure
                }
            }
            .navigationTitle("看板")
            .navigationDestination(for: UUID.self) { boardID in
                BoardScreen(boardID: boardID)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("新建空间", systemImage: "plus") { createSpace() }
                }
            }
        }
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .task {
            reload()
            // 冒烟测试用：带参数启动时直接进入第一个看板。
            if ProcessInfo.processInfo.arguments.contains("-openFirstBoard"),
               let first = boards.values.first?.first {
                path = [first.id]
            }
        }
    }

    private func content(repository: SwiftDataBoardRepository) -> some View {
        List {
            ForEach(spaces) { space in
                Section(space.name) {
                    let items = boards[space.id] ?? []
                    if items.isEmpty {
                        Text("还没有看板")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    ForEach(items) { board in
                        NavigationLink(value: board.id) {
                            BoardRow(board: board)
                        }
                    }
                    Button {
                        createBoard(in: space.id)
                    } label: {
                        Label("新建看板", systemImage: "plus")
                            .font(.footnote)
                    }
                }
            }
            if spaces.isEmpty {
                EmptyStateView(title: "还没有空间", message: "先建一个空间，再往里放看板。")
            }
        }
        .listStyle(.insetGrouped)
    }

    private var failure: some View {
        EmptyStateView(
            title: "无法打开数据",
            message: "本地数据未能加载，请重启应用后再试。"
        )
    }

    private func reload() {
        guard let repository = model.repository else { return }
        spaces = (try? repository.spaceList()) ?? []
        var map: [UUID: [BoardSummary]] = [:]
        for space in spaces {
            map[space.id] = (try? repository.boards(in: space.id)) ?? []
        }
        boards = map
    }

    private func createSpace() {
        guard let repository = model.repository else { return }
        _ = try? repository.createSpace(name: "新空间")
        reload()
    }

    private func createBoard(in spaceID: UUID) {
        guard let repository = model.repository else { return }
        let boardID = try? repository.createBoard(name: "新看板", in: spaceID, background: .defaultSolid)
        reload()
        if let boardID { path.append(boardID) }
    }
}

private struct BoardRow: View {
    var board: BoardSummary

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(BackgroundCatalog.linearGradient(for: board.background.gradientID))
                .frame(width: 40, height: 28)
                .overlay {
                    if board.background.kind == .solid {
                        Rectangle()
                            .fill(Color(hex: board.background.colorHex ?? "#3E8E68"))
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(board.name).font(.body)
                Text("\(board.columnCount) 列 · \(board.cardCount) 张卡片")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 0)
            if board.isStarred {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .font(.caption)
            }
        }
    }
}
