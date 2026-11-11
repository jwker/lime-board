import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// macOS 主窗口的看板首页：加星标、最近查看、按空间分组。
struct MacHomeView: View {
    @Environment(MacAppModel.self) private var model

    private var sections: HomeBoardSections {
        HomeBoardSections(spaces: model.spaces, boardsBySpace: model.boardsBySpace)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.spaces.isEmpty {
                    EmptyStateView(
                        title: "还没有空间",
                        message: "空间用来给看板分组，先建一个。",
                        actionTitle: "新建空间"
                    ) {
                        model.createSpace()
                    }
                } else {
                    if !sections.starred.isEmpty {
                        section("加星标", boards: sections.starred)
                    }
                    if !sections.recent.isEmpty {
                        section("最近查看", boards: sections.recent)
                    }
                    ForEach(sections.grouped, id: \.space.id) { group in
                        section(group.space.name, boards: group.boards)
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("看板")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showsArchive = true
                } label: {
                    Image(systemName: "archivebox")
                }
                .help("归档")
                .accessibilityIdentifier("open-archive")
            }
        }
        .sheet(isPresented: Binding(
            get: { model.showsArchive },
            set: { model.showsArchive = $0 }
        )) {
            if let repository = model.repository {
                ArchiveView(model: ArchiveModel(repository: repository)) {
                    model.reload()
                }
                .frame(minWidth: 480, minHeight: 520)
            }
        }
    }

    private func section(_ title: String, boards: [BoardSummary]) -> some View {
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
            }
        }
    }
}
