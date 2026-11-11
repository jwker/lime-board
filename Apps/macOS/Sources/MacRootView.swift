import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 主窗口：侧边栏（空间与看板）+ 详情（看板页）。
struct MacRootView: View {
    @Environment(MacAppModel.self) private var model
    private let appLocale = Locale(identifier: "zh_Hans_CN")
    /// 首次打开时侧边栏要展开，否则只看到一条空白的详情区。
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columnVisibility) {
            VStack(spacing: 0) {
                // 「看板」不能用 List 的 selection 实现：选中项无法通过点击被设回 nil。
                Button {
                    model.selectedBoardID = nil
                } label: {
                    Label("看板", systemImage: "square.grid.2x2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(model.selectedBoardID == nil ? Color.accentColor.opacity(0.15) : Color.clear)
                .accessibilityIdentifier("sidebar-home")

                List(selection: $model.selectedBoardID) {
                ForEach(model.spaces) { space in
                    Section(space.name) {
                        ForEach(model.boardsBySpace[space.id] ?? []) { board in
                            Label(board.name, systemImage: board.isStarred ? "star.fill" : "square.grid.2x2")
                                .tag(board.id)
                        }
                    }
                }
                if model.spaces.isEmpty {
                    Text("还没有空间")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                }
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
                .onChange(of: model.selectedSpaceID) { _, newValue in
                    _ = newValue
                }
            }
        } detail: {
            if model.selectedBoardID == nil {
                MacHomeView(selectedBoardID: $model.selectedBoardID)
            } else if let boardID = model.selectedBoardID, let board = model.currentBoard, board.id == boardID {
                MacBoardScreen()
            } else if let message = model.failureMessage {
                EmptyStateView(title: "无法打开数据", message: message)
            } else if model.spaces.isEmpty {
                EmptyStateView(
                    title: "还没有空间",
                    message: "空间用来给看板分组，先建一个。",
                    actionTitle: "新建空间"
                ) {
                    model.createSpace()
                }
            } else {
                EmptyStateView(
                    title: "选择一个看板",
                    message: "从左侧选一个看板，或用 ⌘N 新建一个。",
                    actionTitle: "新建看板"
                ) {
                    model.createBoard()
                }
            }
        }
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
    }
}

/// 看板页：背景与列布局。列数由窗口宽度推导，没有紧凑/展开两态。
struct MacBoardScreen: View {
    @Environment(MacAppModel.self) private var model
    @State private var showsBackgroundImporter = false
    @State private var detailCardID: UUID?
    @State private var coverDetailModel: CardDetailModel?
    @State private var showsCoverImporter = false

    var body: some View {
        Group {
            if let board = model.currentBoard {
                BoardBackgroundView(
                    background: board.background,
                    backgroundImage: board.background.imageName.flatMap(model.images.backgroundImage(named:))
                ) {
                    if model.columns.isEmpty {
                        EmptyStateView(
                            title: "还没有列",
                            message: "用菜单里的「新建列」开始。"
                        )
                    } else {
                        BoardColumnsView(
                            columns: model.columns,
                            cards: { model.cardsByColumn[$0] ?? [] },
                            onOpenCard: { cardID in detailCardID = cardID },
                            onAddCard: { columnID in
                                if let repository = model.repository {
                                    _ = try? repository.createCard(title: "新卡片", in: columnID)
                                    model.reloadBoard()
                                }
                            },
                            onMoveCard: { request in
                                guard let repository = model.repository else { return }
                                Task { @MainActor in
                                    try? request.apply(to: repository)
                                    model.reloadBoard()
                                }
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
                            },
                            coverImage: { card in
                                card.coverImageName.flatMap(model.images.coverImage(named:))
                            }
                        )
                    }
                }
                .navigationTitle(board.name)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("设置背景图片…", systemImage: "photo") {
                                showsBackgroundImporter = true
                            }
                            Button("移除背景", systemImage: "xmark.circle") {
                                model.clearBackground()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                .fileImporter(
                    isPresented: $showsBackgroundImporter,
                    allowedContentTypes: [.image]
                ) { result in
                    if case .success(let url) = result {
                        model.setBackgroundImage(from: url)
                    }
                }
                .fileImporter(
                    isPresented: $showsCoverImporter,
                    allowedContentTypes: [.image]
                ) { result in
                    if case .success(let url) = result, let detail = coverDetailModel {
                        model.setCoverImage(from: url, for: detail)
                    }
                }
                .onAppear {
                    if model.openFirstCardAfterLaunch,
                       detailCardID == nil,
                       let first = model.columns.first.flatMap({ model.cardsByColumn[$0.id]?.first }) {
                        detailCardID = first.id
                        model.openFirstCardAfterLaunch = false
                    }
                }
                .sheet(isPresented: Binding(
                    get: { detailCardID != nil },
                    set: { if !$0 { detailCardID = nil } }
                ), onDismiss: { model.reloadBoard() }) {
                    if let cardID = detailCardID, let repository = model.repository {
                        let detailModel = CardDetailModel(
                            cardID: cardID,
                            repository: repository,
                            images: model.images
                        )
                        CardDetailView(model: detailModel) {
                            coverDetailModel = detailModel
                            showsCoverImporter = true
                        }
                        .frame(minWidth: 520, minHeight: 620)
                    }
                }
            } else {
                EmptyStateView(title: "选择一个看板", message: "从左侧选一个看板。")
            }
        }
    }
}
