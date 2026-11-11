import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// iPhone 与 iPad 的首页：加星标、最近查看、按空间分组三组看板。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var spaces: [SpaceSummary] = []
    @State private var boards: [UUID: [BoardSummary]] = [:]
    @State private var path: [UUID] = []
    @State private var showsArchive = false

    private var sections: HomeBoardSections {
        HomeBoardSections(spaces: spaces, boardsBySpace: boards)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.repository != nil {
                    content
                } else {
                    EmptyStateView(title: "无法打开数据", message: "本地数据未能加载，请重启应用后再试。")
                }
            }
            .navigationTitle("看板")
            .navigationDestination(for: UUID.self) { boardID in
                BoardScreen(boardID: boardID)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("新建空间", systemImage: "plus") { createSpace() }
                        .accessibilityIdentifier("new-space")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("归档", systemImage: "archivebox") { showsArchive = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("home-menu")
                }
            }
            .sheet(isPresented: $showsArchive) {
                if let repository = model.repository {
                    ArchiveView(model: ArchiveModel(repository: repository)) {
                        reload()
                    }
                }
            }
        }
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .task {
            reload()
            if ProcessInfo.processInfo.arguments.contains("-openFirstBoard"),
               let first = boards.values.first?.first {
                path = [first.id]
            }
            if ProcessInfo.processInfo.arguments.contains("-openArchive") {
                // 等首帧渲染完成再弹窗，直接在 task 里设置会被丢掉。
                try? await Task.sleep(for: .milliseconds(300))
                showsArchive = true
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if spaces.isEmpty {
            EmptyStateView(
                title: "还没有空间",
                message: "空间用来给看板分组，先建一个。",
                actionTitle: "新建空间"
            ) {
                createSpace()
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !sections.starred.isEmpty {
                        section("加星标", boards: sections.starred)
                    }
                    ForEach(sections.grouped, id: \.space.id) { group in
                        section(group.space.name, boards: group.boards) {
                            createBoard(in: group.space.id)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private func section(
        _ title: String,
        boards items: [BoardSummary],
        onCreate: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            if items.isEmpty {
                Button {
                    onCreate?()
                } label: {
                    Label("新建看板", systemImage: "plus")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .disabled(onCreate == nil)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150), spacing: 12)],
                    spacing: 14
                ) {
                    ForEach(items) { board in
                        // 不用 NavigationLink 包卡片：星标按钮在卡片内部，
                        // 包在链接里点星标会被当成进入看板。
                        BoardCardView(
                            board: board,
                            coverImage: board.background.imageName.flatMap(model.images.backgroundImage(named:)),
                            onToggleStar: { toggleStar(board.id) }
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { path.append(board.id) }
                    }
                }
                if let onCreate {
                    Button(action: onCreate) {
                        Label("新建看板", systemImage: "plus")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("new-board-\(title)")
                }
            }
        }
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

    private func toggleStar(_ boardID: UUID) {
        guard let repository = model.repository else { return }
        try? repository.toggleStar(boardID)
        reload()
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
