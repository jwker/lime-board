import LimeBoardCore
import SwiftUI

/// 设置页里「本机备份」一节的入口状态。
///
/// 用引用类型：设置页推到备份列表之后，暂存恢复或刷新列表改的是同一个对象，
/// 已经打开的列表能立刻看到新状态，不会停留在推入那一刻的值。
@MainActor
@Observable
public final class LocalBackupsState {
    public var backups: [LocalBackupInfo]
    public var latestText: String
    public var failureText: String?
    public var accountText: String
    public var restoreStagedText: String?
    public var onRefresh: () -> Void
    public var onRestore: (LocalBackupInfo) async -> String?

    public init(
        backups: [LocalBackupInfo] = [],
        latestText: String = "还没有可用备份",
        failureText: String? = nil,
        accountText: String = "",
        restoreStagedText: String? = nil,
        onRefresh: @escaping () -> Void = {},
        onRestore: @escaping (LocalBackupInfo) async -> String? = { _ in nil }
    ) {
        self.backups = backups
        self.latestText = latestText
        self.failureText = failureText
        self.accountText = accountText
        self.restoreStagedText = restoreStagedText
        self.onRefresh = onRefresh
        self.onRestore = onRestore
    }
}

/// 本机备份列表：列出当前账号看得到的完整快照，恢复前需要确认。
public struct LocalBackupsView: View {
    public var state: LocalBackupsState
    @State private var confirming: LocalBackupInfo?
    @State private var restoreAlert: RestoreAlert?

    private struct RestoreAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    public init(state: LocalBackupsState) {
        self.state = state
    }

    public var body: some View {
        List {
            Section {
                if let failure = state.failureText {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if let staged = state.restoreStagedText {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                        Text(staged)
                            .accessibilityIdentifier("local-backup-restore-staged")
                    }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }
                if state.backups.isEmpty {
                    Text("还没有完整备份。应用每次启动前会自动留一份每日备份。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.backups) { backup in
                        row(backup)
                    }
                }
            } header: {
                Text("备份快照")
            } footer: {
                Text("本机备份只在当前 iCloud 账号下显示。恢复时应用会先给当前数据另存一份备份，然后需要退出并重新打开应用才会生效。\n\niCloud 同步不是本机备份：本机备份存在应用的数据目录里，卸载应用会一起消失。")
            }
        }
        .navigationTitle("本机备份")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("刷新", systemImage: "arrow.clockwise") { state.onRefresh() }
            }
        }
        .onAppear { state.onRefresh() }
        .alert(
            "恢复这份备份？",
            isPresented: Binding(
                get: { confirming != nil },
                set: { if !$0 { confirming = nil } }
            )
        ) {
            Button("恢复", role: .destructive) {
                guard let backup = confirming else { return }
                confirming = nil
                Task {
                    if let failure = await state.onRestore(backup) {
                        restoreAlert = RestoreAlert(title: "没能暂存恢复", message: failure)
                    } else {
                        restoreAlert = RestoreAlert(
                            title: "恢复已暂存",
                            message: "已记录恢复请求。请完全退出并重新打开应用，启动时才会执行恢复；恢复前会先给当前数据留一份备份。"
                        )
                    }
                }
            }
            Button("取消", role: .cancel) { confirming = nil }
        } message: {
            if let backup = confirming {
                Text("将用 \(formatTime(backup.createdAt)) 的「\(backup.kind.displayText)」覆盖当前本机数据。恢复前会先备份当前数据；恢复完成后需要退出并重新打开应用。若这份备份属于另一个 iCloud 账号，恢复后会被账号归属检查拦下，不会显示旧账号内容。")
            }
        }
        .alert(
            restoreAlert?.title ?? "",
            isPresented: Binding(
                get: { restoreAlert != nil },
                set: { if !$0 { restoreAlert = nil } }
            ),
            presenting: restoreAlert
        ) { _ in
            Button("好") { restoreAlert = nil }
        } message: { alert in
            Text(alert.message)
        }
    }

    private func row(_ backup: LocalBackupInfo) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(backup.kind.displayText)
                    .accessibilityIdentifier("local-backup-row-\(backup.id)")
                Text("\(formatTime(backup.createdAt)) · \(formatBytes(backup.totalBytes)) · \(backup.mediaFileCount) 张图片")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if backup.accountUserRecordID != nil, !state.accountText.isEmpty {
                    Text(state.accountText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("恢复") {
                confirming = backup
            }
            .font(.footnote)
            .accessibilityIdentifier("local-backup-restore-\(backup.id)")
        }
    }

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter.string(fromByteCount: bytes)
    }
}
