import LimeBoardCore
import SwiftUI

/// 设置页：同步状态、账号、同步开关、立即同步与清空本机数据。
///
/// 细节在同步诊断页，设置页不重复：状态来源、容器、账号、图片同步情况都在那边。
///
/// 设置页用卡片：名字在左、取值在右，和诊断页、归档列表同一套语言。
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
        /// 正在做一次性动作（立即同步），此时按钮置灰。
        public var isBusy: Bool
        /// 当前这次运行是不是连着云端。清空本机数据时用它决定提醒的话怎么写。
        public var syncIsActive: Bool
        /// 待上传的对象。空数组就是没有待上传的改动。
        public var pendingUploads: [PendingUploadItem]
        /// 账本里的总条数。清单只列前若干条时用它说明。
        public var pendingUploadTotal: Int
        /// 「立即同步」这一次的结果。
        public var uploadAttempt: SyncAttempt
        /// 上一次失败的原因，带时间。成功之后为空。
        public var lastFailureText: String?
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
            pendingUploads: [PendingUploadItem] = [],
            pendingUploadTotal: Int = 0,
            uploadAttempt: SyncAttempt = .idle,
            lastFailureText: String? = nil,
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
            self.pendingUploads = pendingUploads
            self.pendingUploadTotal = pendingUploadTotal
            self.uploadAttempt = uploadAttempt
            self.lastFailureText = lastFailureText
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
        iosContent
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

    private var iosContent: some View {
        List {
            Section("同步") {
                LabeledContent("状态") {
                    Text(sync.statusText.isEmpty ? "—" : sync.statusText)
                }
                if let failure = sync.lastFailureText {
                    LabeledContent("上次失败") {
                        Text(failure)
                            .foregroundStyle(.red)
                    }
                }
                LabeledContent("账号") {
                    Text(sync.accountText.isEmpty ? "—" : sync.accountText)
                }
                if sync.syncIsActive {
                    NavigationLink {
                        PendingUploadsView(items: sync.pendingUploads, totalCount: sync.pendingUploadTotal)
                    } label: {
                        LabeledContent("待上传") {
                            Text(sync.pendingUploadTotal == 0 ? "没有" : "\(sync.pendingUploadTotal) 项")
                        }
                    }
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
                    if let attempt = sync.uploadAttempt.displayText {
                        Text(attempt)
                            .font(.footnote)
                            .foregroundStyle(sync.uploadAttempt.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .accessibilityIdentifier("sync-attempt-result")
                    }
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
}
