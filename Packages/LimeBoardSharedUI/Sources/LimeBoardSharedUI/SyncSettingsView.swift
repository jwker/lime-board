import LimeBoardCore
import SwiftUI

/// 设置页：只回答「现在同步正常吗」这一件事。
///
/// 细节在同步诊断页，设置页不重复：状态来源、容器、账号、图片同步情况都在那边。
public struct SyncSettingsView: View {
    public let statusText: String

    public init(statusText: String) {
        self.statusText = statusText
    }

    public var body: some View {
        List {
            Section("同步") {
                LabeledContent("状态") {
                    Text(statusText.isEmpty ? "—" : statusText)
                }
            }
        }
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
