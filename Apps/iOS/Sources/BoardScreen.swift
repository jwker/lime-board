import LimeBoardCore
import LimeBoardSharedUI
import PhotosUI
import SwiftUI

/// 看板页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum BoardSheet: Identifiable {
    case search
    case settings
    case background
    case archive

    var id: String {
        switch self {
        case .search: "search"
        case .settings: "settings"
        case .background: "background"
        case .archive: "archive"
        }
    }
}

/// 卡片详情的路由：用可选的 Identifiable 值驱动 fullScreenCover。
struct CardRoute: Identifiable, Hashable {
    let id: UUID
}

/// 看板页：背景 + 列布局 + 底部胶囊工具栏。
/// iPhone 上可以在紧凑态（一列翻页）与展开态（并排两列）之间切换。
struct BoardScreen: View {
    let boardID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var board: BoardSummary?
    @State private var columns: [ColumnSummary] = []
    @State private var cardsByColumn: [UUID: [CardSummary]] = [:]
    @State private var currentColumnID: UUID?
    /// 详情模型必须常驻：在弹出内容里临时构造时，父视图每次重绘都会新建一个，
    /// 未提交的标题与描述会被重置（实测输入后立刻退回）。
    @State private var detailModel: CardDetailModel?
    /// 看板页只挂一个 .sheet：同一层挂多个时只有最后一个生效。
    @State private var sheet: BoardSheet?
    /// 递增即触发看板末尾的内联新建列。
    @State private var addColumnRequest = 0
    /// 空看板点「新建列」时先把列视图挂上来，内联输入才有地方出现。
    @State private var isAddingFirstColumn = false
    @State private var showsCoverPicker = false
    @State private var showsBackgroundImagePicker = false
    @State private var searchText = ""
    @State private var searchPresented = false
    @State private var detailRoute: CardRoute?
    /// 撤销提示：看板页可撤销的是拖拽与归档。
    @State private var undoPrompt: UndoPrompt?
    /// 底部胶囊工具栏的高度：提示条要浮在它上面，量一次就知道要抬高多少。
    @State private var bottomBarHeight: CGFloat = 0

    /// 搜索在内存里过滤，不走数据库查询（原因见技术方案 11 节）。
    private var searchHits: [SearchHit] {
        guard let repository = model.repository,
              !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return (try? repository.search(searchText, in: boardID)) ?? []
    }
    @State private var backgroundPick: PhotosPickerItem?
    @State private var coverPickCard: CardDetailModel?
    @State private var coverPickItem: PhotosPickerItem?
    /// 视图模式跨看板记住。默认 automatic：iPhone 解析成紧凑态，iPad 用固定列宽。
    @AppStorage("boardColumnsMode") private var modeRaw = BoardColumnsMode.automatic.rawValue
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// 打开菜单时才生成导出文件，避免每次渲染都跑一遍导出。
    /// 搜索面板：顶部搜索框只在面板里出现，点结果进卡片详情。
    private var searchSheet: some View {
        NavigationStack {
            SearchResultsView(query: searchText, hits: searchHits) { cardID in
                sheet = nil
                // 等面板收起来、键盘退下去再弹详情。
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    detailRoute = CardRoute(id: cardID)
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜卡片"
            )
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { sheet = nil }
                }
            }
        }
        .onDisappear { searchText = "" }
    }

    private var currentIndex: Int {
        guard let currentColumnID,
              let index = columns.firstIndex(where: { $0.id == currentColumnID }) else { return 0 }
        return index
    }

    private var export: BoardExportFile? {
        guard let repository = model.repository,
              let data = try? repository.exportBoard(boardID, at: .now) else { return nil }
        return BoardExportFile(filename: "\(board?.name ?? "看板").json", data: data)
    }

    private var mode: BoardColumnsMode {
        BoardColumnsMode(rawValue: modeRaw) ?? .automatic
    }

    /// 界面按解析后的模式显示：automatic 在紧凑宽度下就是紧凑态。
    private var resolvedMode: BoardColumnsMode {
        switch mode {
        case .automatic: sizeClass == .compact ? .compact : .automatic
        case .compact, .expanded: mode
        }
    }

    var body: some View {
        Group {
            if let board {
                BoardBackgroundView(
                    background: board.background,
                    backgroundImage: board.background.imageName.flatMap(model.images.backgroundImage(named:))
                ) {
                    VStack(alignment: .leading, spacing: 4) {
                        headerRow(board)
                        content
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    bottomBar
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: BottomBarHeightKey.self, value: proxy.size.height)
                            }
                        }
                }
            } else {
                EmptyStateView(title: "看板不存在", message: "它可能已被归档。")
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .undoToast(undoPrompt, bottomInset: bottomBarHeight) { outcome in
            if case .restored = outcome { reload() }
        }
        .onPreferenceChange(BottomBarHeightKey.self) { bottomBarHeight = $0 }
        // 系统导航栏整个隐藏，顶栏自己画：叉和标题在同一行紧挨着，
        // 这样标题不会被工具栏的宽度限制挤成胶囊或截断。
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { target in
            switch target {
            case .search:
                searchSheet
            case .settings:
                SettingsView()
            case .background:
                if let board {
                    BackgroundPickerView(
                        current: board.background,
                        onSelect: { background in
                            guard let repository = model.repository else { return }
                            try? repository.setBackground(background, for: boardID)
                            reload()
                        },
                        onPickImage: {
                            sheet = nil
                            backgroundPick = nil
                            showsBackgroundImagePicker = true
                        }
                    )
                }
            case .archive:
                if let repository = model.repository {
                    ArchiveView(model: ArchiveModel(repository: repository)) { reload() }
                }
            }
        }
        .photosPicker(isPresented: $showsBackgroundImagePicker, selection: $backgroundPick, matching: .images)
        .onDisappear { searchText = "" }
        .fullScreenCover(item: $detailRoute, onDismiss: {
            searchText = ""
            reload()
        }) { route in
            if let repository = model.repository {
                detailView(for: route.id, repository: repository)
            }
        }
        .onChange(of: coverPickItem) { _, item in
            guard let item, let model = coverPickCard else { return }
            Task { await applyCover(from: item, to: model) }
        }
        .onChange(of: backgroundPick) { _, item in
            guard let item else { return }
            Task { await applyBackground(from: item) }
        }
        .task(id: boardID) { reload() }
        .onChange(of: model.generation) { reload() }
    }

    @ViewBuilder
    private var content: some View {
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
                onOpenCard: { cardID in openDetail(cardID) },
                onAddCard: { columnID, title in addCard(title: title, to: columnID) },
                onMoveCard: { request in
                    guard let repository = model.repository else { return }
                    // 写库放到下一个主线程周期，先让系统的落下动画跑完，避免"卡一下"。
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
                mode: mode,
                currentColumnID: $currentColumnID,
                addColumnRequest: addColumnRequest
            )
            .animation(.snappy(duration: 0.28), value: modeRaw)
        }
    }

    // MARK: - 底部工具栏

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if resolvedMode == .compact, columns.count > 1 {
                PageDots(count: columns.count, currentIndex: currentIndex, tint: chromeColor)
            }
            HStack(spacing: 18) {
                // 只有一个菜单入口：新建列、背景、导出、设置、归档都在里面。
                Menu {
                    Button("新建列", systemImage: "plus") { requestAddColumn() }
                    Button("背景…", systemImage: "paintpalette") { sheet = .background }
                    if let export {
                        ShareLink(item: export, preview: SharePreview(board?.name ?? "看板")) {
                            Label("导出看板", systemImage: "square.and.arrow.up")
                        }
                    }
                    Divider()
                    Button("设置", systemImage: "gearshape") { sheet = .settings }
                    Button("归档…", systemImage: "archivebox") { sheet = .archive }
                    Button("归档该看板", systemImage: "archivebox", role: .destructive) { archiveBoard() }
                } label: {
                    Image(systemName: "line.3.horizontal")
                }
                .accessibilityIdentifier("board-menu")

                // 视图切换提到外面：一列与两列之间切换用得多，不该埋进菜单。
                if resolvedMode != .automatic {
                    Button {
                        toggleMode()
                    } label: {
                        Image(systemName: resolvedMode == .compact
                              ? "arrow.up.left.and.arrow.down.right"
                              : "arrow.down.right.and.arrow.up.left")
                    }
                    .accessibilityIdentifier("view-mode-toggle")
                    .accessibilityLabel(resolvedMode == .compact ? "展开为两列" : "收起为一列")
                }

                Button {
                    sheet = .search
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityIdentifier("board-search")
                .accessibilityLabel("搜索卡片")
            }
            .font(.system(size: 19, weight: .medium))
            // 底部按钮颜色也跟随看板背景，深色背景上用浅色图标。
            .foregroundStyle(chromeColor)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.bottom, 8)
    }

    /// 压在顶栏上的文字颜色：按看板背景亮度选深浅，跟首页卡片同一套规则。
    private var chromeColor: Color {
        BackgroundStyle.titleColor(for: board?.background ?? .defaultSolid)
    }

    /// 自绘顶栏：关闭按钮在左，标题紧挨在右侧，颜色跟随背景亮度。
    private func headerRow(_ board: BoardSummary) -> some View {
        HStack(spacing: 10) {
            Button {
                undoPrompt?.clear()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(chromeColor)
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityIdentifier("board-close")
            .accessibilityLabel("关闭看板")

            Text(board.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(chromeColor)
                .lineLimit(1)
                .accessibilityIdentifier("board-title")

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.boardHorizontalPadding)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    /// 打开详情：先建好模型并留在 `@State` 上，再驱动 cover。
    private func openDetail(_ cardID: UUID) {
        guard let repository = model.repository else { return }
        detailModel = CardDetailModel(
            cardID: cardID,
            repository: repository,
            images: model.images,
            undoPrompt: undoPrompt
        )
        detailRoute = CardRoute(id: cardID)
    }

    private func detailView(for cardID: UUID, repository: SwiftDataBoardRepository) -> some View {
        let detailModel = detailModel?.cardID == cardID
            ? self.detailModel!
            : CardDetailModel(
                cardID: cardID,
                repository: repository,
                images: model.images,
                undoPrompt: undoPrompt
            )
        return CardDetailView(model: detailModel, refreshToken: model.generation) {
            // 选封面：先记下是哪张卡片，选完再写回。
            coverPickCard = detailModel
            coverPickItem = nil
            showsCoverPicker = true
        }
        .photosPicker(isPresented: $showsCoverPicker, selection: $coverPickItem, matching: .images)
    }

    private func applyCover(from item: PhotosPickerItem, to detailModel: CardDetailModel) async {
        guard let store = model.imageStore,
              let data = try? await item.loadTransferable(type: Data.self) else { return }
        if let original = try? store.saveOriginal(data, in: .covers) {
            try? store.saveThumbnail(data, name: original.name)
            detailModel.setCover(name: original.name, aspect: .wide)
            // 存好就传，传不传得上去不影响本机使用。
            await model.mediaQueue?.uploadNow(name: original.name, folder: .covers)
        }
        coverPickItem = nil
        reload()
    }

    /// 选中的图片复制进应用目录，同时生成模糊底图；数据库里只记文件名。
    private func applyBackground(from item: PhotosPickerItem) async {
        guard let repository = model.repository,
              let store = model.imageStore,
              let data = try? await item.loadTransferable(type: Data.self) else { return }
        do {
            let original = try store.saveOriginal(data, in: .backgrounds)
            try store.saveBlurredBackground(data, name: original.name)
            try repository.setBackground(.image(original.name), for: boardID)
            await model.mediaQueue?.uploadNow(name: original.name, folder: .backgrounds)
        } catch {
            return
        }
        backgroundPick = nil
        reload()
    }

    private func removeBackground() {
        guard let repository = model.repository else { return }
        try? repository.setBackground(.defaultSolid, for: boardID)
        reload()
    }

    // MARK: - 动作

    /// 切换视图时停在当前列：改 span 会让滚动位置被重置，所以在布局更新后把锚点再对齐一次。
    private func toggleMode() {
        let anchor = currentColumnID ?? columns.first?.id
        let next: BoardColumnsMode = resolvedMode == .compact ? .expanded : .compact
        withAnimation(.snappy(duration: 0.28)) {
            modeRaw = next.rawValue
        }
        Task { @MainActor in
            // 先清空再设回，让 scrollPosition 重新滚到同一列。
            currentColumnID = nil
            try? await Task.sleep(for: .milliseconds(30))
            currentColumnID = anchor
        }
    }

    private func reload() {
        guard let repository = model.repository else { return }
        if undoPrompt == nil {
            undoPrompt = UndoPrompt(center: UndoCenter(repository: repository))
        }
        // 打开看板即更新「最近查看」。
        try? repository.openBoard(boardID)
        board = try? repository.board(boardID)
        columns = (try? repository.columns(in: boardID)) ?? []
        var map: [UUID: [CardSummary]] = [:]
        for column in columns {
            map[column.id] = (try? repository.cards(inColumn: column.id)) ?? []
        }
        cardsByColumn = map
        if currentColumnID == nil { currentColumnID = columns.first?.id }
        // 截图与冒烟测试用：带参数启动时直接打开第一张卡片。
        if ProcessInfo.processInfo.arguments.contains("-openSearch") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .search
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-openBackgroundPicker") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .background
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-openFirstCard"),
           let first = columns.first.flatMap({ map[$0.id]?.first }) {
            // 首帧还没稳定时直接弹全屏会被丢掉，等一下再弹。
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                openDetail(first.id)
            }
        }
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
        guard let repository = model.repository else { return }
        try? repository.renameColumn(columnID, to: name)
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
}

/// 底部工具栏的高度。提示条浮在工具栏上方，靠这个值抬高。
private struct BottomBarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 设置页。SYNC状态只给一行摘要，细节在SYNC诊断页。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SyncSettingsView(
                statusText: model.syncStatusText,
                statusSource: model.syncStatusSource,
                diagnostics: model.diagnostics,
                mediaStatus: model.mediaStatusText,
                onRefresh: { Task { await model.refreshSyncDiagnostics() } }
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}


/// 搜索结果宿主：先把搜索框收起（键盘还在时会挡住全屏弹窗），再交给上层打开详情。
struct SearchResultsHost: View {
    let query: String
    let hits: [SearchHit]
    let onOpen: (UUID) -> Void

    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        SearchResultsView(query: query, hits: hits) { cardID in
            dismissSearch()
            onOpen(cardID)
        }
    }
}
