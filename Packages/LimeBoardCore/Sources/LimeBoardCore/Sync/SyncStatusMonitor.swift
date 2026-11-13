import CloudKit
import CoreData
import Foundation
import Observation

/// SYNC阶段的三个取值，与 CloudKit 事件类型一一对应。
public nonisolated enum SyncPhase: String, Sendable, Equatable {
    case setup
    case `import`
    case export

    public var displayText: String {
        switch self {
        case .setup: "准备"
        case .import: "下载"
        case .export: "上传"
        }
    }
}

/// SYNC状态。界面按它显示一句中文，诊断页额外显示数据来源。
public nonisolated enum SyncStatus: Equatable, Sendable {
    /// 不连 CloudKit：本地配置，或降级后以 `.none` 打开。
    case disabled
    /// 账号不可用：未登录、受限、暂时不可用。
    case unavailable(String)
    /// 没有进行中的事件。关联值是上次SYNC完成时间，从未SYNC过时为 `nil`。
    case idle(Date?)
    /// 有事件在跑。
    case syncing(SyncPhase)
    /// 本机有未导出的改动。
    case pending
    /// 事件失败。关联值是文案与时间。
    case error(String, Date)
}

/// 观察 CloudKit SYNC事件、账号状态与本机写入，汇总成一个状态。
///
/// 数据来源按可靠性排序（设计文档 8.2）：事件通知优先，账号状态次之，
/// 本机写入时间再次，回到前台时刷新兜底。事件通知收不到时状态只会停在
/// `idle` / `pending` / `unavailable`，界面照样能用，只是不够精确。
@MainActor
@Observable
public final class SyncStatusMonitor {
    public private(set) var status: SyncStatus = .idle(nil)
    /// 当前状态的来源，诊断页要显示它：事件通知 / 账号状态 / 本机写入。
    public private(set) var source = "尚未开始"

    /// 每个事件的一句描述，Debug 下接到日志上，用来确认事件通知是否真的转发。
    public var onEvent: (@MainActor (String) -> Void)?

    private var observer: NSObjectProtocol?
    private var accountObserver: NSObjectProtocol?
    private let containerIdentifier: String?
    private var lastSyncedAt: Date?
    private var pendingWrite = false
    private var pendingSince: Date?
    private var accountStatus: CloudAccountStatus

    public init(accountStatus: CloudAccountStatus, containerIdentifier: String? = nil) {
        self.accountStatus = accountStatus
        self.containerIdentifier = containerIdentifier
        status = Self.status(for: accountStatus)
        source = "账号状态"
    }

    /// 开始监听。`disabled` 为真时状态固定为「仅保存在本机」。
    public func start(disabled: Bool) {
        if disabled {
            status = .disabled
            source = "SYNC配置"
            return
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
        status = Self.status(for: accountStatus)
        source = "账号状态"

        accountObserver = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAccountStatus()
            }
        }
    }

    /// 账号在运行中变化时重新取状态。完整的切换流程在下次启动处理。
    private func refreshAccountStatus() async {
        guard let containerIdentifier else { return }
        let latest = await CloudAccount.status(containerIdentifier: containerIdentifier)
        accountStatus = latest
        status = Self.status(for: latest)
        source = "账号状态"
        onEvent?("账号状态变化：\(latest.displayText)")
    }

    /// 本机写入后调用。导出事件开始前显示「等待上传」。
    public func noteLocalWrite() {
        guard status != .disabled else { return }
        if case .syncing = status { return }
        pendingWrite = true
        pendingSince = .now
        status = .pending
        source = "本机写入"
    }

    /// 回到前台时调用，用于事件通知不可用时的兜底。
    public func noteForeground() {
        guard status != .disabled else { return }
        // 事件丢失时不要把「等待上传」永远挂着：距上次修改超过 20 秒就按已SYNC显示，
        // 并在来源里写明是推断。真正在传的状态由事件通知覆盖。
        if let since = pendingSince, Date.now.timeIntervalSince(since) > 20 {
            pendingWrite = false
            pendingSince = nil
            status = .idle(lastSyncedAt)
            source = "回到前台（未收到事件）"
        } else if pendingWrite {
            status = .pending
            source = "回到前台"
        } else {
            status = .idle(lastSyncedAt)
            source = "回到前台"
        }
    }

    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        let phase = Self.phase(for: event.type)
        if event.endDate == nil {
            status = .syncing(phase)
            source = "SYNC事件"
            onEvent?("开始 \(phase.rawValue)")
            return
        }
        if event.succeeded {
            lastSyncedAt = event.endDate
            pendingWrite = false
            pendingSince = nil
            status = .idle(lastSyncedAt)
            source = "SYNC事件"
            onEvent?("完成 \(phase.rawValue)")
        } else {
            let reason = event.error.map { SyncErrorText.message(for: $0) } ?? "未知原因"
            status = .error(reason, event.endDate ?? .now)
            source = "SYNC事件"
            onEvent?("失败 \(phase.rawValue)：\(reason)")
        }
    }

    static func phase(for type: NSPersistentCloudKitContainer.EventType) -> SyncPhase {
        switch type {
        case .setup: .setup
        case .import: .import
        case .export: .export
        @unknown default: .setup
        }
    }

    static func status(for accountStatus: CloudAccountStatus) -> SyncStatus {
        switch accountStatus {
        case .available: .idle(nil)
        case .notConfigured: .disabled
        case .disabled: .disabled
        case .noAccount: .unavailable("未登录 iCloud")
        case .restricted: .unavailable("账号受限")
        case .temporarilyUnavailable: .unavailable("iCloud 暂时不可用")
        case .undetermined: .unavailable("无法确定账号状态")
        case .failed(let reason): .unavailable(reason)
        }
    }
}

public extension SyncStatus {
    /// 界面显示的一句话。相对时间用 `RelativeDateTimeFormatter`，不写死「x 分钟前」的算法。
    var displayText: String {
        switch self {
        case .disabled:
            return "仅保存在本机"
        case .unavailable(let reason):
            return "未连接 iCloud：\(reason)"
        case .idle(let date):
            guard let date else { return "已SYNC" }
            // SYNC事件的结束时间可能略微超前于当前时间，按当前时间算。
            let reference = min(date, .now)
            // 一分钟内的都说「刚刚」：相对时间格式器会把它写成「0 秒钟后」，读着别扭。
            if reference.timeIntervalSinceNow > -60 { return "上次SYNC：刚刚" }
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "zh_Hans_CN")
            return "上次SYNC：\(formatter.localizedString(for: reference, relativeTo: .now))"
        case .syncing(let phase):
            return "正在SYNC（\(phase.displayText)）"
        case .pending:
            return "等待上传"
        case .error(let reason, _):
            return "SYNC失败：\(reason)"
        }
    }
}
