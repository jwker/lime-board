import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// macOS 看板页要弹出的面板。
enum MacBoardSheet: Identifiable {
    case search
    case background
    case archive
    case settings
    case syncDiagnostics

    var id: String {
        switch self {
        case .search: "search"
        case .background: "background"
        case .archive: "archive"
        case .settings: "settings"
        case .syncDiagnostics: "syncDiagnostics"
        }
    }
}

/// 主窗口：一个导航栈，首页是看板网格，进入后是看板页。
struct MacRootView: View {
    @Environment(MacAppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            MacHomeView()
                .navigationDestination(for: UUID.self) { boardID in
                    MacBoardScreen(boardID: boardID)
                }
        }
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        .onChange(of: model.generation) { model.reload() }
        .alert(
            "iCloud 账号已变化",
            isPresented: Binding(
                get: { model.accountNotice != nil },
                set: { if !$0 { model.clearAccountNotice() } }
            )
        ) {
            Button("知道了") { model.clearAccountNotice() }
        } message: {
            Text(model.accountNotice ?? "")
        }
        .alert(
            "图片没有传上去",
            isPresented: Binding(
                get: { model.mediaNotice != nil },
                set: { if !$0 { model.clearMediaNotice() } }
            )
        ) {
            Button("知道了") { model.clearMediaNotice() }
        } message: {
            Text(model.mediaNotice ?? "")
        }
    }
}

/// 看板页：背景 + 列布局，顶栏左侧是回首页按钮，右侧是菜单。
struct MacBoardScreen: View {
    let boardID: UUID

    @Environment(MacAppModel.self) private var model
    @State private var board: BoardSummary?
    @State private var columns: [ColumnSummary] = []
    @State private var cardsByColumn: [UUID: [CardSummary]] = [:]
    @State private var detailCardID: UUID?
    /// 详情模型必须常驻：在弹出内容里临时构造时，父视图每次重绘都会新建一个，
    /// 未提交的标题与描述会被重置。
    @State private var detailModel: CardDetailModel?
    @State private var coverDetailModel: CardDetailModel?
    @State private var showsCoverImporter = false
    @State private var showsBackgroundImporter = false
    /// 看板页只挂一个 .sheet：同一层挂多个时只有最后一个生效。
    @State private var sheet: MacBoardSheet?
    @State private var addColumnRequest = 0
    /// 空看板点「新建列」时先把列视图挂上来，内联输入才有地方出现。
    @State private var isAddingFirstColumn = false
    @State private var searchText = ""
    /// 撤销提示：看板页可撤销的是拖拽与归档。
    @State private var undoPrompt: UndoPrompt?

    /// 打开菜单时才生成导出文件；文件名用当前看板名。
    private var export: BoardExportFile? {
        guard let repository = model.repository,
              let data = try? repository.exportBoard(boardID, at: .now) else { return nil }
        return BoardExportFile(filename: "\(board?.name ?? "看板").json", data: data)
    }

    private var searchHits: [SearchHit] {
        guard let repository = model.repository,
              !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return (try? repository.search(searchText, in: boardID)) ?? []
    }

    var body: some View {
        Group {
            if let board {
                BoardBackgroundView(
                    background: board.background,
                    backgroundImage: board.background.imageName.flatMap(model.images.backgroundImage(named:))
                ) {
                    if columns.isEmpty && !isAddingFirstColumn {
                        EmptyStateView(
                            title: "还没有列",
                            message: "建一列，往里面放卡片。",
                            actionTitle: "新建列"
                        ) {
                            requestAddColumn()
                        }
                    } else {
                        BoardColumnsView(
                            columns: columns,
                            cards: { cardsByColumn[$0] ?? [] },
                            onOpenCard: { openDetail($0) },
                            onAddCard: { columnID, title in addCard(title: title, to: columnID) },
                            onMoveCard: { request in
                                guard let repository = model.repository else { return }
                                Task { @MainActor in
                                    if let move = try? request.apply(to: repository) {
                                        undoPrompt?.register(.move(move))
                                    }
                                    reload()
                                }
                            },
                            onAddColumn: { name in createColumn(name: name) },
                            onRenameColumn: { columnID, name in renameColumn(columnID, to: name) },
                            onArchiveColumn: { columnID in archiveColumn(columnID) },
                            onAddColumnCancelled: { isAddingFirstColumn = false },
                            coverImage: { card in
                                card.coverImageName.flatMap(model.images.coverImage(named:))
                            },
                            addColumnRequest: addColumnRequest
                        )
                    }
                }
                .navigationTitle(board.name)
                .toolbar { toolbar }
                .undoToast(undoPrompt) { outcome in
                    if case .restored = outcome { reload() }
                }
                .sheet(item: $sheet) { target in
                    switch target {
                    case .search:
                        VStack(spacing: 0) {
                            // 搜索弹窗的顶栏左侧就是搜索框：系统的 .searchable 要导航栈，
                            // 而 macOS 的弹窗用自绘顶栏，两者凑不到一行。
                            SheetTopBar {
                                TextField("搜卡片", text: $searchText)
                                    .textFieldStyle(.roundedBorder)
                            } actions: {
                                SheetCircleButton(systemImage: "xmark", title: "关闭") { sheet = nil }
                            }
                            Divider()
                            SearchResultsView(query: searchText, hits: searchHits) { cardID in
                                sheet = nil
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(200))
                                    openDetail(cardID)
                                }
                            }
                        }
                        .frame(minWidth: 420, minHeight: 480)
                    case .background:
                        BackgroundPickerView(
                            current: board.background,
                            onSelect: { background in
                                try? model.repository?.setBackground(background, for: boardID)
                                reload()
                            },
                            onPickImage: {
                                sheet = nil
                                showsBackgroundImporter = true
                            }
                        )
                        .frame(minWidth: 460, minHeight: 560)
                    case .settings:
                        VStack(spacing: 0) {
                            SheetTopBar(title: "设置") {
                                SheetCircleButton(systemImage: "xmark", title: "关闭") { sheet = nil }
                            }
                            Divider()
                            SyncSettingsView(
                                statusText: model.syncStatusText,
                                statusSource: model.syncStatusSource,
                                diagnostics: model.diagnostics,
                                mediaStatus: model.mediaStatusText,
                                onRefresh: { Task { await model.refreshSyncDiagnostics() } }
                            )
                        }
                        .frame(minWidth: 420, minHeight: 200)
                    case .syncDiagnostics:
                        VStack(spacing: 0) {
                            SheetTopBar(title: "SYNC诊断") {
                                SheetCircleButton(systemImage: "arrow.clockwise", title: "刷新") {
                                    Task { await model.refreshSyncDiagnostics() }
                                }
                                SheetCircleButton(systemImage: "xmark", title: "关闭") { sheet = nil }
                            }
                            Divider()
                            Group {
                                if let diagnostics = model.diagnostics {
                                    let mediaStatus = model.mediaStatusText
                                    SyncDiagnosticsView(
                                        diagnostics: diagnostics,
                                        statusText: model.syncStatusText,
                                        statusSource: model.syncStatusSource,
                                        mediaStatus: mediaStatus
                                    ) {
                                        Task { await model.refreshSyncDiagnostics() }
                                    }
                                } else {
                                    ProgressView("正在读取当前配置…")
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                        .frame(minWidth: 460, minHeight: 520)
                    case .archive:
                        if let repository = model.repository {
                            ArchiveView(model: ArchiveModel(repository: repository)) { reload() }
                                .frame(minWidth: 480, minHeight: 520)
                        }
                    }
                }
                .fileImporter(
                    isPresented: $showsBackgroundImporter,
                    allowedContentTypes: [.image]
                ) { result in
                    if case .success(let url) = result {
                        model.setBackgroundImage(from: url, for: boardID)
                        reload()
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
                .sheet(isPresented: Binding(
                    get: { detailCardID != nil },
                    set: { if !$0 { detailCardID = nil } }
                ), onDismiss: {
                    searchText = ""
                    reload()
                }) {
                    if let cardID = detailCardID, let repository = model.repository {
                        CardDetailView(
                            model: detailModel ?? CardDetailModel(
                                cardID: cardID,
                                repository: repository,
                                images: model.images,
                                undoPrompt: undoPrompt
                            ),
                            refreshToken: model.generation
                        ) {
                            coverDetailModel = detailModel
                            showsCoverImporter = true
                        }
                        .frame(minWidth: 520, minHeight: 620)
                    }
                }
            } else {
                EmptyStateView(title: "看板不存在", message: "它可能已被归档。")
            }
        }
        .task(id: boardID) { reload() }
        .onChange(of: model.generation) { reload() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                model.path.removeAll()
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .help("回到看板列表")
            .accessibilityIdentifier("board-home")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                sheet = .search
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .help("搜索卡片")
            .accessibilityIdentifier("board-search")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("新建列", systemImage: "plus") { requestAddColumn() }
                Button("背景…", systemImage: "paintpalette") { sheet = .background }
                if let export {
                    ShareLink(item: export, preview: SharePreview(board?.name ?? "看板")) {
                        Label("导出看板", systemImage: "square.and.arrow.up")
                    }
                }
                Button("归档…", systemImage: "archivebox") { sheet = .archive }
                Button("设置…", systemImage: "gearshape") { sheet = .settings }
                Button("SYNC诊断…", systemImage: "stethoscope") { sheet = .syncDiagnostics }
                Divider()
                Button("归档该看板", systemImage: "archivebox") {
                    archiveBoard()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    /// 打开详情：先建好模型并留在 `@State` 上，再驱动 sheet。
    private func openDetail(_ cardID: UUID) {
        guard let repository = model.repository else { return }
        detailModel = CardDetailModel(
            cardID: cardID,
            repository: repository,
            images: model.images,
            undoPrompt: undoPrompt
        )
        detailCardID = cardID
    }

    private func reload() {
        guard let repository = model.repository else { return }
        if undoPrompt == nil {
            undoPrompt = UndoPrompt(center: UndoCenter(repository: repository))
        }
        try? repository.openBoard(boardID)
        board = try? repository.board(boardID)
        columns = (try? repository.columns(in: boardID)) ?? []
        var map: [UUID: [CardSummary]] = [:]
        for column in columns {
            map[column.id] = (try? repository.cards(inColumn: column.id)) ?? []
        }
        cardsByColumn = map
    }

    /// 请求新建列。空看板时列视图还没挂载，先把它挂上，内联输入才有地方出现。
    private func requestAddColumn() {
        isAddingFirstColumn = true
        addColumnRequest += 1
    }

    private func createColumn(name: String) {
        guard let repository = model.repository else { return }
        _ = try? repository.createColumn(name: name, in: boardID)
        reload()
    }

    private func renameColumn(_ columnID: UUID, to name: String) {
        try? model.repository?.renameColumn(columnID, to: name)
        reload()
    }

    private func addCard(title: String, to columnID: UUID) {
        guard let repository = model.repository else { return }
        _ = try? repository.createCard(title: title, in: columnID)
        reload()
    }

    private func archiveColumn(_ columnID: UUID) {
        guard let repository = model.repository else { return }
        let name = columns.first(where: { $0.id == columnID })?.name ?? "列"
        do {
            try repository.archiveColumn(columnID)
        } catch {
            return
        }
        undoPrompt?.register(.archive(ObjectRef(.column, columnID), name: name))
        reload()
    }

    /// 归档看板：留在看板页，让提示条把「撤销」递到手边。
    private func archiveBoard() {
        guard let repository = model.repository else { return }
        do {
            try repository.archiveBoard(boardID)
        } catch {
            return
        }
        undoPrompt?.register(.archive(ObjectRef(.board, boardID), name: board?.name ?? "看板"))
        reload()
    }

    private func clearBackground() {
        model.clearBackground(for: boardID)
        reload()
    }
}
