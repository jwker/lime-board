import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 首页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum HomeSheet: Identifiable {
    case newSpace
    case newBoard(UUID)
    case renameSpace(SpaceSummary)
    case archive

    var id: String {
        switch self {
        case .newSpace: "newSpace"
        case .newBoard(let id): "newBoard-\(id)"
        case .renameSpace(let space): "renameSpace-\(space.id)"
        case .archive: "archive"
        }
    }
}

/// iPhone 与 iPad 的首页：加星标、按空间分组两组看板。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var spaces: [SpaceSummary] = []
    @State private var boards: [UUID: [BoardSummary]] = [:]
    @State private var path: [UUID] = []
    /// 首页只有一个 sheet 目标：同一层挂多个 .sheet 只会最后一个生效。
    @State private var sheet: HomeSheet?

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
                    Button("新建空间", systemImage: "plus") { sheet = .newSpace }
                        .accessibilityIdentifier("new-space")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("归档", systemImage: "archivebox") { sheet = .archive }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("home-menu")
                }
            }
            .sheet(item: $sheet) { target in
                switch target {
                case .newSpace:
                    TextPromptSheet(title: "新建空间", placeholder: "空间名", confirmTitle: "创建") { name in
                        createSpace(named: name)
                    }
                case .newBoard(let spaceID):
                    BoardCreateSheet { name, background in
                        createBoard(named: name, background: background, in: spaceID)
                    }
                case .renameSpace(let space):
                    TextPromptSheet(
                        title: "重命名空间",
                        placeholder: "空间名",
                        initialText: space.name,
                        confirmTitle: "保存"
                    ) { name in
                        renameSpace(space.id, to: name)
                    }
                case .archive:
                    if let repository = model.repository {
                        ArchiveView(model: ArchiveModel(repository: repository)) {
                            reload()
                        }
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
            if ProcessInfo.processInfo.arguments.contains("-openNewSpace") {
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .newSpace
            }
            if ProcessInfo.processInfo.arguments.contains("-openArchive") {
                // 等首帧渲染完成再弹窗，直接在 task 里设置会被丢掉。
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .archive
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
                sheet = .newSpace
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !sections.starred.isEmpty {
                        section("加星标", boards: sections.starred)
                    }
                    ForEach(sections.grouped, id: \.space.id) { group in
                        section(group.space.name, boards: group.boards) {
                            sheet = .newBoard(group.space.id)
                        } onMenu: { action in
                            switch action {
                            case .rename:
                                sheet = .renameSpace(group.space)
                            case .archive:
                                archiveSpace(group.space.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    enum SpaceMenuAction { case rename, archive }

    private func section(
        _ title: String,
        boards items: [BoardSummary],
        onCreate: (() -> Void)? = nil,
        onMenu: ((SpaceMenuAction) -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                if let onMenu {
                    Menu {
                        Button("重命名") { onMenu(.rename) }
                        Button("归档", systemImage: "archivebox", role: .destructive) { onMenu(.archive) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("space-menu-\(title)")
                }
            }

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
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                            Text("新建看板")
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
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

    private func renameSpace(_ id: UUID, to name: String) {
        guard let repository = model.repository else { return }
        try? repository.renameSpace(id, to: name)
        reload()
    }

    private func archiveSpace(_ id: UUID) {
        guard let repository = model.repository else { return }
        try? repository.archiveSpace(id)
        reload()
    }

    private func createSpace(named name: String) {
        guard let repository = model.repository else { return }
        _ = try? repository.createSpace(name: name)
        reload()
    }

    private func createBoard(named name: String, background: BoardBackground, in spaceID: UUID) {
        guard let repository = model.repository else { return }
        let boardID = try? repository.createBoard(name: name, in: spaceID, background: background)
        reload()
        if let boardID { path.append(boardID) }
    }
}
