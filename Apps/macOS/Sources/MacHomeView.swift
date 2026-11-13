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
    /// 撤销提示：首页只归档空间这一类动作。
    @State private var undoPrompt: UndoPrompt?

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
                                        archiveSpace(group.space)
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
        .undoToast(undoPrompt) { outcome in
            if case .restored = outcome { model.reload() }
        }
        .onChange(of: model.path) { _, newPath in
            // 进了看板页就不再显示首页的撤销入口：换一个页面，语义已经变了。
            if !newPath.isEmpty { undoPrompt?.clear() }
        }
        .task { ensureUndoPrompt() }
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

    /// 归档空间：写库成功才登记撤销，写失败不给出撤不回来的提示条。
    private func archiveSpace(_ space: SpaceSummary) {
        guard let repository = model.repository else { return }
        do {
            try repository.archiveSpace(space.id)
        } catch {
            return
        }
        ensureUndoPrompt()
        undoPrompt?.register(.archive(ObjectRef(.space, space.id), name: space.name))
        model.reload()
    }

    /// 撤销中心要仓储，仓储是启动后才有的，所以用到时才建。
    private func ensureUndoPrompt() {
        guard undoPrompt == nil, let repository = model.repository else { return }
        undoPrompt = UndoPrompt(center: UndoCenter(repository: repository))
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
