import LimeBoardCore
import SwiftUI

/// 设置页：SYNC只给一行摘要，细节在SYNC诊断页。
///
/// 摘要就是 `SyncStatus.displayText` 那一句。用户想知道「SYNC在不在动」时看它就够；
/// 数据来源、容器、账号这些细节归SYNC诊断页，设置页不重复。
///
/// macOS 上不列「SYNC诊断」入口：那个入口在看板页的菜单里，弹窗顶部有自己画的顶栏，
/// 塞不进导航栈。
public struct SyncSettingsView: View {
    public let statusText: String
    /// 状态的来源，SYNC诊断页要显示它。
    public let statusSource: String
    public let diagnostics: SyncDiagnostics?
    /// 图片同步的状态，诊断页里显示。
    public let mediaStatus: String?
    public let onRefresh: (@MainActor () -> Void)?

    public init(
        statusText: String,
        statusSource: String = "",
        diagnostics: SyncDiagnostics? = nil,
        mediaStatus: String? = nil,
        onRefresh: (@MainActor () -> Void)? = nil
    ) {
        self.statusText = statusText
        self.statusSource = statusSource
        self.diagnostics = diagnostics
        self.mediaStatus = mediaStatus
        self.onRefresh = onRefresh
    }

    public var body: some View {
        List {
            Section("SYNC") {
                LabeledContent("状态") {
                    Text(statusText.isEmpty ? "—" : statusText)
                }
                #if !os(macOS)
                if let diagnostics {
                    NavigationLink("SYNC诊断") {
                        SyncDiagnosticsView(
                            diagnostics: diagnostics,
                            statusText: statusText,
                            statusSource: statusSource,
                            mediaStatus: mediaStatus,
                            onRefresh: onRefresh
                        )
                    }
                }
                #endif
            }
        }
        #if !os(macOS)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
