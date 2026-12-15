import LimeBoardCore
import LimeBoardSharedUI
import PhotosUI
import SwiftUI

/// 看板页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum BoardSheet: Identifiable {
    case search
    case background

    var id: String {
        switch self {
        case .search: "search"
        case .background: "background"
        }
    }
}

/// 卡片详情的路由。导航栈里的一页，用它驱动 destination。
struct CardRoute: Identifiable, Hashable {
    let id: UUID
}

/// 看板页：背景 + 列布局 + 底部胶囊工具栏。
/// iPhone 上可以在紧凑态（一列翻页）与展开态（并排两列）之间切换。
struct BoardScreen: View {
    let boardID: UUID
    /// 打开卡片详情：往导航栈里推一页，而不是弹面板。
    let onOpenCard: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @State private var board: BoardSummary?
    @State private var columns: [ColumnSummary] = []
    @State private var cardsByColumn: [UUID: [CardSummary]] = [:]
    @State private var currentColumnID: UUID?
    /// 看板页只挂一个 .sheet：同一层挂多个时只有最后一个生效。
    @State private var sheet: BoardSheet?
    /// 递增即触发看板末尾的内联新建列。
    @State private var addColumnRequest = 0
    /// 空看板点「新建列」时先把列视图挂上来，内联输入才有地方出现。
    @State private var isAddingFirstColumn = false
    @State private var showsBackgroundImagePicker = false
    @State private var searchText = ""
    @State private var searchPresented = false
    /// 撤销提示：看板页可撤销的是拖拽与归档。
    @State private var undoPrompt: UndoPrompt?
    /// 底部胶囊工具栏的高度：提示条要浮在它上面，量一次就知道要抬高多少。
    @State private var bottomBarHeight: CGFloat = 0

    /// 搜索在内存里过滤，不走数据库查询（原因见技术方案 11 节）。
    @State private var searchHits: [SearchHit] = []
    /// 首次读取看板失败：显示错误与重试，不伪装成「看板不存在」。
    @State private var loadFailed = false
    @State private var backgroundPick: PhotosPickerItem?
    /// 视图模式跨看板记住。默认 automatic：iPhone 解析成紧凑态，iPad 用固定列宽。
    @AppStorage("boardColumnsMode") private var modeRaw = BoardColumnsMode.automatic.rawValue
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// 启动参数 `-openFirstCard` 只推一次详情页。
    @State private var didOpenFirstCard = false
    /// 打开菜单时才生成导出文件，避免每次渲染都跑一遍导出。
    /// 搜索面板：顶部搜索框只在面板里出现，点结果进卡片详情。
    private var searchSheet: some View {
        NavigationStack {
            SearchResultsView(query: searchText, hits: searchHits) { cardID in
                sheet = nil
                // 等面板收起来、键盘退下去再推详情页。
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    onOpenCard(cardID)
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

    @ViewBuilder
    private func sheetContent(for target: BoardSheet) -> some View {
        switch target {
        case .search:
            searchSheet
        case .background:
            backgroundSheet
        }
    }

    @ViewBuilder
    private var backgroundSheet: some View {
        if let board {
            BackgroundPickerView(
                current: board.background,
                onSelect: { selectBackground($0) },
                onPickImage: {
                    sheet = nil
                    backgroundPick = nil
                    showsBackgroundImagePicker = true
                }
            )
        }
    }

    private func selectBackground(_ background: BoardBackground) {
        guard let repository = model.repository else { return }
        do {
            try repository.setBackground(background, for: boardID)
        } catch {
            model.notices.report(error, title: "设置背景失败")
            return
        }
        reload()
    }

    private func cardDetail(for route: CardRoute) -> some View {
        CardDetailPage(
            cardID: route.id,
            undoPrompt: undoPrompt
        ) {
            reload()
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        if let board {
            boardChrome
        } else if loadFailed {
            EmptyStateView(
                title: "读取看板失败",
                message: "本机数据这次没读出来，内容没有被改动。",
                actionTitle: "重试"
            ) {
                loadFailed = false
                reload()
            }
        } else {
            EmptyStateView(title: "看板不存在", message: "它可能已被归档。")
        }
    }

    @ViewBuilder
    private var boardChrome: some View {
        if let board {
            BoardBackgroundView(
                background: board.background,
                backgroundImage: board.background.imageName.flatMap(model.images.backgroundImage(named:))
            ) {
                content
            }
            .overlay(alignment: .top) {
                if board.background.kind == .image {
                    navigationBarScrim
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
        }
    }

    private var currentIndex: Int {
        guard let currentColumnID,
              let index = columns.firstIndex(where: { $0.id == currentColumnID }) else { return 0 }
        return index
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
        pageContent
        // 标题与返回入口都交给系统导航栏：左侧是系统返回按钮，
        // 页面边缘的左滑返回是导航栈自带的手势；导航栏背景隐藏，看板背景整片透上来。
        .navigationTitle(board?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
        .toolbarColorScheme(chromeColorScheme, for: .navigationBar)
        .undoToast(undoPrompt, bottomInset: bottomBarHeight) { outcome in
            if case .restored = outcome { reload() }
        }
        .onPreferenceChange(BottomBarHeightKey.self) { bottomBarHeight = $0 }
        .sheet(item: $sheet) { target in
            sheetContent(for: target)
        }
        .photosPicker(isPresented: $showsBackgroundImagePicker, selection: $backgroundPick, matching: .images)
        .onDisappear { searchText = "" }
        // 卡片详情是导航栈里的一页。目的地声明在这里，页面才能拿到看板页的
        // 撤销提示与图片存储。
        .navigationDestination(for: CardRoute.self) { route in
            cardDetail(for: route)
        }
        .onChange(of: backgroundPick) { _, item in
            guard let item else { return }
            Task { await applyBackground(from: item) }
        }
        .task(id: boardID) { reload() }
        .onChange(of: model.generation) { reload() }
        .onChange(of: searchText) { _, _ in refreshSearch() }
    }

    @ViewBuilder
    private var content: some View {
        VStack(spacing: 0) {
            if let warning = model.syncWarningText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(warning)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 12)
                .accessibilityIdentifier("sync-warning-banner")
            }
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
                onOpenCard: { cardID in onOpenCard(cardID) },
                onAddCard: { columnID, title in addCard(title: title, to: columnID) },
                onMoveCard: { request in
                    guard let repository = model.repository else { return }
                    // 写库放到下一个主线程周期，先让系统的落下动画跑完，避免"卡一下"。
                    Task { @MainActor in
                        do {
                            let move = try repository.performTransaction {
                                try request.apply(to: repository)
                            }
                            if let move {
                                undoPrompt?.register(.move(move))
                            }
                        } catch {
                            // 事务失败整次回滚，界面重读旧排布，不登记撤销。
                            model.notices.report(error, title: "移动卡片失败")
                        }
                        reload()
                    }
                },
                onMoveColumn: { columnID, direction in moveColumn(columnID, direction: direction) },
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
                    Divider()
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

    /// 压在背景上的控件颜色：按看板背景亮度选深浅，跟首页卡片同一套规则。
    /// 底部胶囊工具栏与页码点用它；导航栏内容用 `chromeColorScheme` 表达同一件事。
    private var chromeColor: Color {
        BackgroundStyle.titleColor(for: board?.background ?? .defaultSolid)
    }

    /// 导航栏内容的配色。背景深就给浅色内容，背景浅就给深色内容。
    /// 导航栏背景隐藏后，标题与返回箭头直接压在背景上，不取色会看不清。
    private var chromeColorScheme: ColorScheme {
        BackgroundStyle.prefersDarkText(for: board?.background ?? .defaultSolid) ? .light : .dark
    }

    /// 导航栏那一条局部渐变。导航栏背景是隐藏的，标题与返回箭头直接压在图片上，
    /// 遇到浅色照片会看不清。整屏遮罩去掉了，所以只铺导航栏这一条。
    private var navigationBarScrim: some View {
        GeometryReader { proxy in
            // 读到的顶部安全区是状态栏加导航栏，再加一点让淡出落在导航栏下方。
            let height = max(proxy.safeAreaInsets.top, 44) + 24
            LinearGradient(
                colors: [.black.opacity(0.35), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(false)
    }

    /// 打开详情：先建好模型并留在 `@State` 上，再驱动 cover。
    /// 选中的图片复制进应用目录，同时生成背景图；数据库里只记文件名。
    private func applyBackground(from item: PhotosPickerItem) async {
        guard let repository = model.repository,
              let store = model.imageStore else { return }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.notices.report("读不出选中的图片。", title: "设置背景失败")
            backgroundPick = nil
            return
        }
        do {
            let original = try store.saveOriginal(data, in: .backgrounds)
            try store.saveBackgroundImage(data, name: original.name)
            try repository.setBackground(.image(original.name), for: boardID)
            await model.mediaQueue?.uploadNow(name: original.name, folder: .backgrounds)
        } catch {
            model.notices.report(error, title: "设置背景失败")
            backgroundPick = nil
            return
        }
        backgroundPick = nil
        reload()
    }

    private func removeBackground() {
        guard let repository = model.repository else { return }
        do {
            try repository.setBackground(.defaultSolid, for: boardID)
        } catch {
            model.notices.report(error, title: "移除背景失败")
            return
        }
        reload()
    }

    private func refreshSearch() {
        guard let repository = model.repository,
              !searchText.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchHits = []
            return
        }
        do {
            searchHits = try repository.search(searchText, in: boardID)
        } catch {
            // 搜索失败保留上一次结果并提示，不把它当成「没有结果」。
            model.notices.report(error, title: "搜索失败")
        }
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
        // 这里只读，不写。重读由数据变化触发，如果重读里再写库，写入又会触发重读，
        // 页面会以每秒几十次的频率自激下去（见 ADR-0018）。
        do {
            board = try repository.board(boardID)
            loadFailed = false
        } catch {
            // 读失败保留上一份快照，不清成「看板不存在」。
            model.notices.report(error, title: "读取看板失败")
            if board == nil { loadFailed = true }
            return
        }
        do {
            columns = try repository.columns(in: boardID)
        } catch {
            model.notices.report(error, title: "读取列失败")
            return
        }
        var map: [UUID: [CardSummary]] = [:]
        for column in columns {
            do {
                map[column.id] = try repository.cards(inColumn: column.id)
            } catch {
                model.notices.report(error, title: "读取卡片失败")
                map[column.id] = cardsByColumn[column.id]
            }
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
           !didOpenFirstCard,
           let first = columns.first.flatMap({ map[$0.id]?.first }) {
            // 只推一次：看板页每次刷新都会走到这里，推第二页会叠出两个详情。
            didOpenFirstCard = true
            // 首帧还没稳定时直接推页会被丢掉，等一下再推。
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                onOpenCard(first.id)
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
        do {
            _ = try repository.createColumn(name: name, in: boardID)
        } catch {
            model.notices.report(error, title: "新建列失败")
            return
        }
        reload()
    }

    private func renameColumn(_ columnID: UUID, to name: String) {
        guard let repository = model.repository else { return }
        do {
            try repository.renameColumn(columnID, to: name)
        } catch {
            model.notices.report(error, title: "重命名列失败")
            return
        }
        reload()
    }

    private func addCard(title: String, to columnID: UUID) {
        guard let repository = model.repository else { return }
        do {
            _ = try repository.createCard(title: title, in: columnID)
        } catch {
            model.notices.report(error, title: "新建卡片失败")
            return
        }
        reload()
    }

    /// 列菜单的「左移 / 右移」一次挪一格。目标下标从当前列快照算出，交给仓储写入。
    private func moveColumn(_ columnID: UUID, direction: ColumnMoveDirection) {
        guard let repository = model.repository,
              let index = columns.firstIndex(where: { $0.id == columnID }) else { return }
        let target = direction == .left ? index - 1 : index + 1
        guard columns.indices.contains(target) else { return }
        do {
            try repository.moveColumn(columnID, to: target)
        } catch {
            model.notices.report(error, title: "移动列失败")
            return
        }
        reload()
        followMovedColumn(columnID)
    }

    /// 页码与当前列跟着被移动的那一列走。同一列在页内换了位置时，
    /// scrollPosition 认为绑定值没变、不会重新对齐，所以清一次再设回去。
    private func followMovedColumn(_ columnID: UUID) {
        if currentColumnID == columnID {
            currentColumnID = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                currentColumnID = columnID
            }
        } else {
            currentColumnID = columnID
        }
    }

    private func archiveColumn(_ columnID: UUID) {
        guard let repository = model.repository else { return }
        let name = columns.first(where: { $0.id == columnID })?.name ?? "列"
        do {
            try repository.archiveColumn(columnID)
        } catch {
            model.notices.report(error, title: "归档列失败")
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
            model.notices.report(error, title: "归档看板失败")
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
