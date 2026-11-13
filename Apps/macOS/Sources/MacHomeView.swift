import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// macOS 首页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum MacHomeSheet: Identifiable {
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

/// macOS 主窗口的看板首页：加星标、按空间分组。
struct MacHomeView: View {
    @Environment(MacAppModel.self) private var model

    /// 同一层只能挂一个 .sheet，所以首页的面板统一由这个枚举驱动。
    @State private var sheet: MacHomeSheet?

    private var sections: HomeBoardSections {
        HomeBoardSections(spaces: model.spaces, boardsBySpace: model.boardsBySpace)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.isLoading {
                    ProgressView("正在读取本机数据…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if model.spaces.isEmpty {
                    EmptyStateView(
                        title: "还没有空间",
                        message: "空间用来给看板分组，先建一个。",
                        actionTitle: "新建空间"
                    ) {
                        sheet = .newSpace
                    }
                } else {
                    if !sections.starred.isEmpty {
                        section("加星标", boards: sections.starred)
                    }
                    ForEach(sections.grouped, id: \.space.id) { group in
                        section(group.space.name, boards: group.boards, spaceID: group.space.id)
                            .overlay(alignment: .topTrailing) {
                                Menu {
                                    Button("重命名") { sheet = .renameSpace(group.space) }
                                    Button("归档", systemImage: "archivebox", role: .destructive) {
                                        model.archiveSpace(group.space.id)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .accessibilityIdentifier("space-menu-\(group.space.name)")
                            }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("看板")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    sheet = .newSpace
                } label: {
                    Label("新建空间", systemImage: "plus")
                }
                .help("新建空间")
                .accessibilityIdentifier("new-space")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    sheet = .archive
                } label: {
                    Image(systemName: "archivebox")
                }
                .help("归档")
                .accessibilityIdentifier("open-archive")
            }
        }
        .sheet(item: $sheet) { target in
            switch target {
            case .newSpace:
                TextPromptSheet(title: "新建空间", placeholder: "空间名", confirmTitle: "创建") { name in
                    model.createSpace(named: name)
                }
                .frame(minWidth: 360, minHeight: 160)
            case .newBoard(let spaceID):
                BoardCreateSheet { name, background in
                    model.createBoard(named: name, background: background, in: spaceID)
                }
                .frame(minWidth: 420, minHeight: 300)
            case .renameSpace(let space):
                TextPromptSheet(
                    title: "重命名空间",
                    placeholder: "空间名",
                    initialText: space.name,
                    confirmTitle: "保存"
                ) { name in
                    model.renameSpace(space.id, to: name)
                }
                .frame(minWidth: 360, minHeight: 160)
            case .archive:
                if let repository = model.repository {
                    ArchiveView(model: ArchiveModel(repository: repository)) {
                        model.reload()
                    }
                    .frame(minWidth: 480, minHeight: 520)
                }
            }
        }
    }

    private func section(_ title: String, boards: [BoardSummary], spaceID: UUID? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 16)], spacing: 18) {
                ForEach(boards) { board in
                    BoardCardView(
                        board: board,
                        coverImage: board.background.imageName.flatMap(model.images.backgroundImage(named:)),
                        onToggleStar: {
                            if let repository = model.repository {
                                try? repository.toggleStar(board.id)
                                model.reload()
                            }
                        }
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { model.path.append(board.id) }
                }
                if let spaceID {
                    NewBoardTile {
                        sheet = .newBoard(spaceID)
                    }
                    .accessibilityIdentifier("new-board-\(title)")
                }
            }

        }
    }
}
