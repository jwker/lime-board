import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// macOS 首页要弹出的面板。同一层只能挂一个 .sheet，所以用这个枚举统一驱动。
enum MacHomeSheet: Identifiable {
    case newSpace
    case newBoard(UUID)
    case renameSpace(SpaceSummary)
    case archive
    case settings
    case syncDiagnostics

    var id: String {
        switch self {
        case .newSpace: "newSpace"
        case .newBoard(let id): "newBoard-\(id)"
        case .renameSpace(let space): "renameSpace-\(space.id)"
        case .archive: "archive"
        case .settings: "settings"
        case .syncDiagnostics: "syncDiagnostics"
        }
    }
}

/// macOS 主窗口的看板首页：加星标、按空间分组。
struct MacHomeView: View {
    @Environment(MacAppModel.self) private var model

    /// 同一层只能挂一个 .sheet，所以首页的面板统一由这个枚举驱动。
    @State private var sheet: MacHomeSheet?
    /// 导出完成后告诉用户写到哪儿了。
    @State private var exportedTo: String?
    @State private var exportError: String?

    /// 导入导出用的服务。仓储与图片存储都现成。
    private var spaceTransfer: SpaceTransfer? {
        guard let repository = model.repository else { return nil }
        return SpaceTransfer(repository: repository, imageStore: model.imageStore)
    }

    /// 导出一个空间。macOS 上让用户选个位置写进去。
    private func exportSpace(_ space: SpaceSummary) {
        guard let transfer = spaceTransfer else { return }
        do {
            guard let folder = try SpaceExportAction.export(space: space, transfer: transfer) else { return }
            exportedTo = folder.path
        } catch {
            exportError = error.localizedDescription
        }
    }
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
                                SpaceMenu(
                                    space: group.space,
                                    onRename: { sheet = .renameSpace(group.space) },
                                    onExport: { exportSpace(group.space) },
                                    onArchive: { archiveSpace(group.space) }
                                )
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
                    Image(systemName: "plus")
                }
                .help("新建空间")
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
                .help("更多")
                .accessibilityIdentifier("home-menu")
            }
        }
        .alert("已导出", isPresented: Binding(
            get: { exportedTo != nil },
            set: { if !$0 { exportedTo = nil } }
        )) {
            Button("好") { exportedTo = nil }
        } message: {
            Text(exportedTo ?? "")
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("好") { exportError = nil }
        } message: {
            Text(exportError ?? "")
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
            case .settings:
                settingsSheet
            case .syncDiagnostics:
                VStack(spacing: 0) {
                    SheetTopBar(title: "同步诊断") {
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
                .frame(minWidth: 460, minHeight: 430)
            }
        }
    }

    /// 设置页的弹窗。
    ///
    /// 单独拆出来：它跟 `section(...)` 的结果串在一起时，整个表达式的类型推导会慢到
    /// 编不出来。
    private var settingsSheet: some View {
        VStack(spacing: 0) {
            SheetTopBar(title: "设置") {
                SheetCircleButton(systemImage: "xmark", title: "关闭") { sheet = nil }
            }
            Divider()
            SyncSettingsView(
                sync: SyncSettingsView.SyncState(
                    statusText: model.syncStatusText,
                    syncEnabled: model.syncEnabledPreference,
                    canToggleSync: model.canToggleSync,
                    accountText: model.accountText,
                    syncChangePendingRestart: model.syncChangePendingRestart,
                    syncIsActive: model.isSyncEnabled,
                    onSyncEnabledChanged: { model.setSyncEnabled($0) },
                    onSyncNow: { Task { await model.syncNow() } },
                    onClearLocalData: { model.clearLocalData() }
                ),
                transfer: spaceTransfer,
                onImported: { _ in model.reload() }
            )
        }
        .frame(minWidth: 420)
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

/// 空间卡片右上角的菜单。
///
/// 单独拆成一个视图：它跟 `section(...)` 的结果串在一起时，整个表达式的类型推导
/// 会慢到编不出来。
private struct SpaceMenu: View {
    let space: SpaceSummary
    let onRename: () -> Void
    let onExport: () -> Void
    let onArchive: () -> Void

    var body: some View {
        Menu {
            Button("重命名", action: onRename)
            Button("导出…", action: onExport)
            Button("归档", systemImage: "archivebox", role: .destructive, action: onArchive)
        } label: {
            Image(systemName: "ellipsis")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityIdentifier("space-menu-\(space.name)")
    }
}
