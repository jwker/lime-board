import LimeBoardCore
import SwiftUI

/// 设置页：同步状态、账号、同步开关、立即同步与清空本机数据。
///
/// 细节在同步诊断页，设置页不重复：状态来源、容器、账号、图片同步情况都在那边。
///
/// macOS 用卡片：名字在左、取值在右，和诊断页、归档列表同一套语言。
/// iOS 保持列表形态。
public struct SyncSettingsView: View {
    /// 同步这一块要显示什么、能操作什么。
    ///
    /// 打包成一个结构体传进来：参数一多，SwiftUI 的类型推导就会变慢，
    /// 视图体大到一定程度会编不出来。
    public struct SyncState {
        /// 状态那一行的文字。
        public var statusText: String
        /// 同步开关的取值。改动立即保存，下次启动生效。
        public var syncEnabled: Bool
        /// `false` 时不显示开关与「立即同步」（`local` 配置不连云端）。
        public var canToggleSync: Bool
        /// 登录的账号。CloudKit 不给邮箱，给的是容器里的用户记录 ID。
        public var accountText: String
        /// 开关改了但当前这次运行还没按新值打开数据库。
        public var syncChangePendingRestart: Bool
        /// 正在做一次性动作（传图片），此时按钮置灰。
        public var isBusy: Bool
        /// 当前这次运行是不是连着云端。清空本机数据时用它决定提醒的话怎么写。
        public var syncIsActive: Bool
        /// 切换开关。
        public var onSyncEnabledChanged: (Bool) -> Void
        /// 立即同步。
        public var onSyncNow: () -> Void
        /// 清空本机数据。
        public var onClearLocalData: () -> Void

        public init(
            statusText: String = "",
            syncEnabled: Bool = true,
            canToggleSync: Bool = false,
            accountText: String = "",
            syncChangePendingRestart: Bool = false,
            isBusy: Bool = false,
            syncIsActive: Bool = false,
            onSyncEnabledChanged: @escaping (Bool) -> Void = { _ in },
            onSyncNow: @escaping () -> Void = {},
            onClearLocalData: @escaping () -> Void = {}
        ) {
            self.statusText = statusText
            self.syncEnabled = syncEnabled
            self.canToggleSync = canToggleSync
            self.accountText = accountText
            self.syncChangePendingRestart = syncChangePendingRestart
            self.isBusy = isBusy
            self.syncIsActive = syncIsActive
            self.onSyncEnabledChanged = onSyncEnabledChanged
            self.onSyncNow = onSyncNow
            self.onClearLocalData = onClearLocalData
        }
    }

    /// 清空本机数据要二次确认：这一步删掉的是用户自己的数据，误触不得。
    @State private var showsClearConfirmation = false

    public let sync: SyncState
    /// 导入能力。传 nil 就不显示这一节。
    public var transfer: SpaceTransfer?
    public var onImported: (UUID) -> Void = { _ in }

    public init(
        sync: SyncState,
        transfer: SpaceTransfer? = nil,
        onImported: @escaping (UUID) -> Void = { _ in }
    ) {
        self.sync = sync
        self.transfer = transfer
        self.onImported = onImported
    }

    /// 清空本机数据的提醒。同步开着与关着，说法不一样。
    private var clearWarning: String {
        sync.syncIsActive
            ? "这会删掉这台设备上的所有空间、看板与卡片。同步开着，这些删除也会同步到云端，等于把云端那份一起删掉。"
            : "这会删掉这台设备上的所有空间、看板与卡片。云端的数据不动，下次同步会重新拉回来。"
    }

    public var body: some View {
        Group {
            #if os(macOS)
            macContent
            #else
            iosContent
            #endif
        }
        .confirmationDialog(
            "清空本机数据？",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("清空", role: .destructive) { sync.onClearLocalData() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(clearWarning)
        }
    }

    #if os(macOS)
    private var macContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        Text("状态")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 88, alignment: .leading)
                        Text(sync.statusText.isEmpty ? "—" : sync.statusText)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        Text("账号")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 88, alignment: .leading)
                        Text(sync.accountText.isEmpty ? "—" : sync.accountText)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if sync.canToggleSync {
                        HStack(alignment: .firstTextBaseline, spacing: 20) {
                            Text("同步到 iCloud")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 88, alignment: .leading)
                            Toggle("同步到 iCloud", isOn: Binding(
                                get: { sync.syncEnabled },
                                set: { sync.onSyncEnabledChanged($0) }
                            ))
                            .labelsHidden()
                        }

                        if sync.syncChangePendingRestart {
                            Text("改动已保存，下次启动应用后生效。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Button {
                                sync.onSyncNow()
                            } label: {
                                if sync.isBusy {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            .disabled(sync.isBusy)
                            .accessibilityIdentifier("sync-now")
                            Spacer(minLength: 0)
                        }
                    }

                    Text("配置、容器、账号与图片同步的详情在「同步诊断」里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("本机数据")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    Button(role: .destructive) {
                        showsClearConfirmation = true
                    } label: {
                        Label("清空本机数据", systemImage: "trash")
                    }
                    .accessibilityIdentifier("clear-local-data")
                    Text(clearWarning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06))
                }

                if let transfer {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("导入")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                        SpaceImportSection(transfer: transfer, onImported: onImported)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06))
                            }
                    }
                }
            }
            .padding(20)
        }
    }
    #else
    private var iosContent: some View {
        List {
            Section("同步") {
                LabeledContent("状态") {
                    Text(sync.statusText.isEmpty ? "—" : sync.statusText)
                }
                LabeledContent("账号") {
                    Text(sync.accountText.isEmpty ? "—" : sync.accountText)
                }
                if sync.canToggleSync {
                    Toggle("同步到 iCloud", isOn: Binding(
                        get: { sync.syncEnabled },
                        set: { sync.onSyncEnabledChanged($0) }
                    ))
                    if sync.syncChangePendingRestart {
                        Text("改动已保存，下次启动应用后生效。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        sync.onSyncNow()
                    } label: {
                        if sync.isBusy {
                            ProgressView()
                        } else {
                            Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(sync.isBusy)
                    .accessibilityIdentifier("sync-now")
                }
            }
            Section("本机数据") {
                Button("清空本机数据", systemImage: "trash", role: .destructive) {
                    showsClearConfirmation = true
                }
                .accessibilityIdentifier("clear-local-data")
                Text(clearWarning)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let transfer {
                Section("导入") {
                    SpaceImportSection(transfer: transfer, onImported: onImported)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
    #endif
}
