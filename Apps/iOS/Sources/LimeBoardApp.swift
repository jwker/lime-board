import LimeBoardCore
import OSLog
import LimeBoardSharedUI
import SwiftUI

@main
struct LimeBoardApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-dragHarness") {
                DragHarnessView()
            } else {
                HomeView()
                    .environment(model)
            }
        }
    }
}

/// 应用级状态：只负责建立仓储，其余状态由各界面自己持有。
@MainActor
@Observable
final class AppModel {
    enum State {
        case ready(SwiftDataBoardRepository)
        case failed(String)
    }

    private(set) var state: State
    let profile: SyncProfile
    /// 以 `.none` 打开同一个数据库，不连 CloudKit。降级阶梯的验证入口，仅 Debug 可由启动参数打开。
    let syncDisabled: Bool
    let imageStore: ImageStore?
    private(set) var diagnostics: SyncDiagnostics?
    private(set) var accountNotice: String?
    let images: MediaImages

    init() {
        let profile = Self.resolveProfile()
        let syncDisabled = Self.resolveSyncDisabled()
        self.profile = profile
        self.syncDisabled = syncDisabled
        Self.logStartup(profile: profile, syncDisabled: syncDisabled)
        let store = (try? ImageStore.root(for: profile)).map(ImageStore.init(root:))
        imageStore = store
        images = MediaImages(store: store)
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-resetStore") {
                try? ModelContainerFactory.eraseStore(for: profile)
            }
            let repository = try ModelContainerFactory.makeRepository(for: profile, disableSync: syncDisabled)
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? store : nil,
                    archiveOneCard: args.contains("-seedArchived")
                )
            }
            state = .ready(repository)
        } catch {
            syncLog.error("打开数据库失败 \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
        }
        Task { await refreshSyncDiagnostics() }
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
    }


    // MARK: - SYNC诊断与账号归属

    /// 读账号状态、刷新诊断字段，并在账号变过时先导出备份再提示。
    func refreshSyncDiagnostics() async {
        if syncDisabled {
            diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: .disabled)
            return
        }
        guard let identifier = profile.containerIdentifier else {
            diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: .notConfigured)
            return
        }
        let status = await CloudAccount.status(containerIdentifier: identifier)
        syncLog.notice("账号状态 \(status.displayText, privacy: .public)")
        if status == .available,
           let current = await CloudAccount.currentUserRecordID(containerIdentifier: identifier) {
            let stored = AccountOwnershipStore.load(for: profile)
            if let stored, stored.userRecordID != current {
                let backup = exportBackup()
                syncLog.error("账号归属不一致，已导出备份 \(backup?.path ?? "失败", privacy: .public)")
                accountNotice = "本机数据属于上一个 iCloud 账号。已导出备份：\(backup?.path ?? "导出失败")"
                try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
            } else if stored == nil {
                try? AccountOwnershipStore.save(AccountOwnership(userRecordID: current), for: profile)
            }
        }
        diagnostics = SyncDiagnosticsBuilder.make(profile: profile, accountStatus: status)
    }

    func clearAccountNotice() {
        accountNotice = nil
    }

    /// 把所有看板导出成一份备份。账号切换可能清空本机库，提示之前先留一份可读副本。
    private func exportBackup() -> URL? {
        guard let repository else { return nil }
        var documents: [BoardExportDocument] = []
        for space in (try? repository.spaceList()) ?? [] {
            for board in (try? repository.boards(in: space.id)) ?? [] {
                guard let data = try? repository.exportBoard(board.id, at: .now),
                      let document = try? BoardExporter.decode(data) else { continue }
                documents.append(document)
            }
        }
        return try? SyncBackup.write(documents)
    }

    /// 编译条件决定取值，Debug 构建允许 `-syncProfile` 覆盖。
    /// 编译条件写在 project.yml 的构建配置里；没有定义时按生产文件名运行，等同于改造前的位置。
    private static func resolveProfile() -> SyncProfile {
        #if SYNC_PROFILE_DEVELOPER
        let fallback = SyncProfile.developer
        #elseif SYNC_PROFILE_PRODUCTION
        let fallback = SyncProfile.production
        #else
        let fallback = SyncProfile.production
        #endif
        #if DEBUG
        return SyncProfile.resolve(
            fallback: fallback,
            arguments: ProcessInfo.processInfo.arguments,
            allowOverride: true
        )
        #else
        return fallback
        #endif
    }

    /// 启动时打印一行：当前连的是哪份数据。防误用的第二层，调试时看控制台就能确认。
    private static func logStartup(profile: SyncProfile, syncDisabled: Bool) {
        let database = (try? ModelContainerFactory.storeURL(for: profile))?.path ?? "未知"
        let media = (try? ImageStore.root(for: profile))?.path ?? "未知"
        let container = syncDisabled ? "已停用" : (profile.containerIdentifier ?? "无")
        syncLog.notice("SYNC配置 \(profile.rawValue, privacy: .public) 容器 \(container, privacy: .public) 数据库 \(database, privacy: .public) 图片 \(media, privacy: .public)")
    }

    /// `-syncDisabled` 只给 Debug 用：验证「同一个库带与不带 CloudKit 各打开一次」。
    private static func resolveSyncDisabled() -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-syncDisabled")
        #else
        return false
        #endif
    }

}

private let syncLog = Logger(subsystem: "com.jwker.limeboard", category: "sync")
