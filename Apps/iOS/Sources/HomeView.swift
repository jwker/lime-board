import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 首页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum HomeSheet: Identifiable {
    case newSpace
    case newBoard(UUID)
    case renameSpace(SpaceSummary)
    case archive
    case settings
    case syncDiagnostics
    /// 导出的文件夹，交给分享面板。
    case shareExport(URL)

    var id: String {
        switch self {
        case .newSpace: "newSpace"
        case .newBoard(let id): "newBoard-\(id)"
        case .renameSpace(let space): "renameSpace-\(space.id)"
        case .archive: "archive"
        case .settings: "settings"
        case .syncDiagnostics: "syncDiagnostics"
        case .shareExport(let url): "shareExport-\(url.path)"
        }
    }
}

/// 设置页。同步状态只给一行摘要，细节在同步诊断页。
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// 导入导出用的服务。仓储与图片存储都现成。
    private var spaceTransfer: SpaceTransfer? {
        guard let repository = model.repository else { return nil }
        return SpaceTransfer(repository: repository, imageStore: model.imageStore)
    }

    var body: some View {
        NavigationStack {
            SyncSettingsView(
                sync: SyncSettingsView.SyncState(
                    statusText: model.syncStatusText,
                    syncEnabled: model.syncEnabledPreference,
                    canToggleSync: model.canToggleSync,
                    accountText: model.accountText,
                    syncChangePendingRestart: model.syncChangePendingRestart,
                    isBusy: model.syncAttempt.isRunning,
                    syncIsActive: model.syncIsActiveThisRun,
                    pendingUploads: model.pendingUploads,
                    pendingUploadTotal: model.pendingUploadCount,
                    uploadAttempt: model.syncAttempt,
                    lastFailureText: model.lastFailureText,
                    onSyncEnabledChanged: { model.setSyncEnabled($0) },
                    onSyncNow: { Task { await model.syncNow() } },
                    onClearLocalData: { model.clearLocalData() }
                ),
                transfer: spaceTransfer
            )
                .navigationTitle("设置")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

/// 同步诊断页：只读页面，显示配置、容器、账号与本机数据。
struct SyncDiagnosticsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let diagnostics = model.diagnostics {
                    SyncDiagnosticsView(
                        diagnostics: diagnostics,
                        statusText: model.syncStatusText,
                        statusSource: model.syncStatusSource,
                        pendingText: model.pendingUploadText,
                        lastUploadText: model.lastSyncedText,
                        failureText: model.lastFailureText,
                        mediaStatus: model.mediaStatusText
                    ) {
                        Task { await model.refreshSyncDiagnostics() }
                    }
                } else {
                    ProgressView("正在读取当前配置…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("同步诊断")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// iPhone 与 iPad 的首页：加星标、按空间分组两组看板。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var spaces: [SpaceSummary] = []
    @State private var exportError: String?
    @State private var boards: [UUID: [BoardSummary]] = [:]

    /// 导出用的服务。仓储与图片存储都现成。
    private var spaceTransfer: SpaceTransfer? {
        guard let repository = model.repository else { return nil }
        return SpaceTransfer(repository: repository, imageStore: model.imageStore)
    }

    /// 导出一个空间。写好后交给分享面板。
    private func exportSpace(_ space: SpaceSummary) {
        guard let transfer = spaceTransfer else { return }
        do {
            guard let folder = try SpaceExportAction.export(space: space, transfer: transfer) else { return }
            sheet = .shareExport(folder)
        } catch {
            exportError = error.localizedDescription
        }
    }
    @State private var path = NavigationPath()
    /// 首页只有一个 sheet 目标：同一层挂多个 .sheet 只会最后一个生效。
    @State private var sheet: HomeSheet?
    /// 撤销提示：首页只归档空间这一类动作。
    @State private var undoPrompt: UndoPrompt?
    /// 应用前后台状态。回到前台时重算同步状态并向云端拉一次。
    @Environment(\.scenePhase) private var scenePhase
    /// 「改用当前账号」的二次确认。
    @State private var showsAccountSwitchConfirmation = false

    private var sections: HomeBoardSections {
        HomeBoardSections(spaces: spaces, boardsBySpace: boards)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.isLoading {
                    ProgressView("正在读取本机数据…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.repository != nil {
                    VStack(spacing: 0) {
                        if let conflict = model.accountConflict {
                            accountConflictBanner(conflict)
                        }
                        content
                    }
                } else {
                    EmptyStateView(title: "无法打开数据", message: "本地数据未能加载，请重启应用后再试。")
                }
            }
            .navigationTitle("看板")
            .navigationDestination(for: UUID.self) { boardID in
                BoardScreen(boardID: boardID) { cardID in
                    path.append(CardRoute(id: cardID))
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("新建空间", systemImage: "plus") { sheet = .newSpace }
                        .accessibilityIdentifier("new-space")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("归档列表…", systemImage: "archivebox") { sheet = .archive }
                        Button("设置…", systemImage: "gearshape") { sheet = .settings }
                        Button("同步诊断…", systemImage: "stethoscope") { sheet = .syncDiagnostics }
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
                case .settings:
                    SettingsView()
                case .syncDiagnostics:
                    SyncDiagnosticsSheet()
                case .shareExport(let folder):
                    SpaceExportShareSheet(folder: folder)
                }
            }
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
        // 描述与评论里的图靠它取附件，弹窗、详情页都从根上继承。
        .environment(\.mediaImages, model.images)
        .undoToast(undoPrompt) { outcome in
            if case .restored = outcome { reload() }
        }
        .alert(
            "iCloud 账号",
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
        .alert(
            "数据可能被清掉过",
            isPresented: Binding(
                get: { model.missedDataNotice != nil },
                set: { if !$0 { model.clearMissedDataNotice() } }
            )
        ) {
            Button("知道了") { model.clearMissedDataNotice() }
        } message: {
            Text(model.missedDataNotice ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到前台：事件通知丢了也靠这一次重算，否则「等待上传」会一直挂着。
            if phase == .active { model.noteForeground() }
        }
        .confirmationDialog(
            "改用当前 iCloud 账号？",
            isPresented: $showsAccountSwitchConfirmation,
            titleVisibility: .visible
        ) {
            Button("改用当前账号", role: .destructive) { model.requestAccountSwitch() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("下次启动应用时会先把整库复制一份，再清空本机数据，然后从当前账号重新同步。没上传过的改动只能从备份里找回来。")
        }
        .onChange(of: model.dataGeneration) { openLaunchTargetIfNeeded() }
        .onChange(of: model.generation) { reload() }
        .onChange(of: path.count) { _, newCount in
            // 进了看板页就不再显示首页的撤销入口：换一个页面，语义已经变了。
            if newCount > 0 { undoPrompt?.clear() }
        }
        .task {
            openLaunchTargetIfNeeded()
            if ProcessInfo.processInfo.arguments.contains("-openNewSpace") {
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .newSpace
            }
            if ProcessInfo.processInfo.arguments.contains("-openArchive") {
                // 等首帧渲染完成再弹窗，直接在 task 里设置会被丢掉。
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .archive
            }
            if ProcessInfo.processInfo.arguments.contains("-openSettings") {
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .settings
            }
            if ProcessInfo.processInfo.arguments.contains("-openSyncDiagnostics") {
                try? await Task.sleep(for: .milliseconds(300))
                sheet = .syncDiagnostics
            }
        }
    }

    /// 本机数据属于另一个 iCloud 账号时的常驻提醒。两个动作都要人能看懂后果。
    private func accountConflictBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("iCloud 账号不一致", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("导出本机数据") {
                    if let file = model.exportLocalData() {
                        sheet = .shareExport(file)
                    } else {
                        exportError = "没能把本机数据导出来，请重试。"
                    }
                }
                .buttonStyle(.bordered)
                Button("改用当前账号…") { showsAccountSwitchConfirmation = true }
                    .buttonStyle(.bordered)
            }
            .font(.footnote)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12))
        .accessibilityIdentifier("account-conflict-banner")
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
                            case .export:
                                exportSpace(group.space)
                            case .archive:
                                archiveSpace(group.space)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    enum SpaceMenuAction { case rename, export, archive }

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
                        Button("导出…") { onMenu(.export) }
                        Button("归档", systemImage: "archivebox", role: .destructive) { onMenu(.archive) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.footnote)
                            .foregroundStyle(Color.primary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("space-menu-\(title)")
                }
            }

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
                if let onCreate {
                    NewBoardTile {
                        onCreate()
                    }
                    .accessibilityIdentifier("new-board-\(title)")
                }
            }
        }
    }

    /// 启动参数指定的落地页。数据是异步准备好的，所以要等 `dataGeneration` 变化后再来一次，
    /// 否则 `.task` 跑的时候列表还是空的。
    private func openLaunchTargetIfNeeded() {
        reload()
        guard path.isEmpty,
              ProcessInfo.processInfo.arguments.contains("-openFirstBoard"),
              let first = boards.values.first?.first else { return }
        path.append(first.id)
    }

    private func reload() {
        guard let repository = model.repository else { return }
        if undoPrompt == nil {
            undoPrompt = UndoPrompt(center: UndoCenter(repository: repository))
        }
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

    private func archiveSpace(_ space: SpaceSummary) {
        guard let repository = model.repository else { return }
        do {
            try repository.archiveSpace(space.id)
        } catch {
            return
        }
        undoPrompt?.register(.archive(ObjectRef(.space, space.id), name: space.name))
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
