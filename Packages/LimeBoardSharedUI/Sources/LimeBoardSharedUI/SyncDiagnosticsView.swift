import LimeBoardCore
import SwiftUI

/// SYNC诊断：只读页面，显示当前构建连的是哪份数据、账号状态与归属。
///
/// 不放任何用户内容——看板名、卡片标题、评论都不出现在这里。
public struct SyncDiagnosticsView: View {
    public let diagnostics: SyncDiagnostics
    public let onRefresh: (@MainActor () -> Void)?
    public let statusText: String
    public let statusSource: String
    /// 图片同步的状态：还有多少张没传上去、上次为什么失败。
    public let mediaStatus: String?

    public init(
        diagnostics: SyncDiagnostics,
        statusText: String = "",
        statusSource: String = "",
        mediaStatus: String? = nil,
        onRefresh: (@MainActor () -> Void)? = nil
    ) {
        self.diagnostics = diagnostics
        self.onRefresh = onRefresh
        self.statusText = statusText
        self.statusSource = statusSource
        self.mediaStatus = mediaStatus
    }

    public var body: some View {
        List {
            Section("SYNC状态") {
                row("当前", statusText.isEmpty ? "—" : statusText)
                row("来源", statusSource.isEmpty ? "—" : statusSource)
                if let mediaStatus, !mediaStatus.isEmpty {
                    row("图片", mediaStatus)
                }
            }

            Section("SYNC配置") {
                row("配置", diagnostics.profile.rawValue)
                row("容器", diagnostics.containerIdentifier ?? "无")
                row("环境", diagnostics.environmentNote)
                row("账号", diagnostics.accountStatus.displayText)
            }

            Section("本机数据") {
                row("数据库", diagnostics.databasePath)
                row("大小", diagnostics.databaseSizeText)
                row("图片目录", diagnostics.mediaPath)
                row("图片占用", diagnostics.mediaSizeText)
            }

            Section("账号归属") {
                if let recorded = diagnostics.recordedAccountID {
                    row("记录", recorded)
                } else {
                    Text("尚未记录")
                        .foregroundStyle(.secondary)
                }
                if let file = diagnostics.accountFileURL {
                    row("文件", file.path)
                }
            }

            Section {
                Text("CloudKit 环境由签名描述文件决定，运行时代码读不到，所以这里只说明来源，不显示猜测值。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("SYNC诊断")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            // macOS 的弹窗用自绘顶栏，刷新按钮在那里。
            if let onRefresh {
                ToolbarItem(placement: .primaryAction) {
                    Button("刷新", systemImage: "arrow.clockwise") { onRefresh() }
                }
            }
            #endif
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
