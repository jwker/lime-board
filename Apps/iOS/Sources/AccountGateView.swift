import SwiftUI

/// 本机数据属于另一个 iCloud 账号时的拦截页。
///
/// 这一页不叠在其它界面上面：`AppModel.state` 是 `.accountMismatch` 时，根视图只渲染
/// 这一页，旧账号的数据连库都没打开，屏幕上看不到它的任何内容。
///
/// 只有一个动作：换成当前账号的数据。没有导出，也没有「稍后再说」——旧账号的内容
/// 属于另一个 Apple ID 下的用户，留在本机不该被当前登录的人看到或带走。
struct AccountGateView: View {
    let mismatch: AccountMismatch
    /// 上一次切换失败的原因。非空时显示在按钮上方。
    let errorText: String?
    /// 正在删本机数据、重新开库。期间按钮置灰，避免连点。
    let isWorking: Bool
    let onAdopt: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("iCloud 账号不一致", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("account-gate-title")

                Text("你现在的 iCloud 账号是\(mismatch.currentAccountText)，这台设备上的数据属于\(mismatch.localAccountText)。")
                    .font(.body)

                Text("上一个账号的数据不会显示，也不能导出。原来的看板与卡片都还在那个账号自己的 iCloud 里，用原来的 Apple ID 重新登录就能看到。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if mismatch.pendingUploadCount > 0 {
                    Label(
                        "这台设备上还有 \(mismatch.pendingUploadCount) 项改动没上传过。切换前会先给本机旧账号数据留一份备份，登回原账号后可以在「设置 → 本机备份」里恢复。",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("account-gate-error")
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button(action: onAdopt) {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("切换到当前账号的数据")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)
                .accessibilityIdentifier("account-gate-adopt")

                Text("点下去会先备份这台设备上属于旧账号的数据（含图片），再删掉它并从当前账号重新下载。备份只有原账号能看到和恢复。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .background(.bar)
        }
        .background(Color(.systemGroupedBackground))
    }
}

#Preview("账号不一致") {
    AccountGateView(
        mismatch: AccountMismatch(
            localUserRecordID: "9D82DBF7-1111-2222-3333-444455556666",
            currentUserRecordID: "1A2B3C4D-5555-6666-7777-888899990000",
            pendingUploadCount: 3
        ),
        errorText: nil,
        isWorking: false,
        onAdopt: {}
    )
}
