import LimeBoardCore
import SwiftUI

/// 设置页：只回答「现在同步正常吗」这一件事。
///
/// 细节在同步诊断页，设置页不重复：状态来源、容器、账号、图片同步情况都在那边。
///
/// macOS 用卡片：名字在左、取值在右，和诊断页、归档列表同一套语言。
/// iOS 保持列表形态。
public struct SyncSettingsView: View {
    public let statusText: String

    public init(statusText: String) {
        self.statusText = statusText
    }

    public var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text("状态")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 88, alignment: .leading)
                Text(statusText.isEmpty ? "—" : statusText)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06))
            }

            Text("配置、容器、账号与图片同步的详情在「同步诊断」里。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        #else
        List {
            Section("同步") {
                LabeledContent("状态") {
                    Text(statusText.isEmpty ? "—" : statusText)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
