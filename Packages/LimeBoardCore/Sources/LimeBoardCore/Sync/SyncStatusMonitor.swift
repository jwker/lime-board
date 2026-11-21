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

/// 一次SYNC事件的结束摘要。
///
/// 待上传账本靠它结账：`startedAt` 是导出快照的起点，那之前落盘的改动一定在
/// 这次导出里。事件通知本身同时带着开始与结束时间，所以即使开始那条通知丢了，
/// 结账也照样准。
public nonisolated struct SyncEventOutcome: Equatable, Sendable {
    public var phase: SyncPhase
    public var succeeded: Bool
    public var startedAt: Date
    public var endedAt: Date
    /// 失败原因，中文。成功时为 `nil`。
    public var failureReason: String?

    public init(
        phase: SyncPhase,
        succeeded: Bool,
        startedAt: Date,
        endedAt: Date,
        failureReason: String? = nil
    ) {
        self.phase = phase
        self.succeeded = succeeded
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.failureReason = failureReason
    }
}

/// SYNC状态。界面按它显示一句中文，诊断页额外显示数据来源。
public nonisolated enum SyncStatus: Equatable, Sendable {
    /// 不连 CloudKit：本地配置，或降级后以 `.none` 打开。
    case disabled
    /// 账号不可用：未登录、受限、暂时不可用。
    case unavailable(String)
    /// 没有进行中的事件，也没有待上传改动。关联值是上次SYNC完成时间，从未SYNC过时为 `nil`。
    case idle(Date?)
    /// 有事件在跑。
    case syncing(SyncPhase)
    /// 本机有未导出的改动。
    case pending
    /// 事件失败。关联值是文案与时间。
    case error(String, Date)
}

/// 观察 CloudKit SYNC事件、账号状态，汇总成一个状态。
///
/// 数据来源按可靠性排序（设计文档 8.2）：事件通知优先，账号状态次之，
/// 本机写入时间再次，回到前台时刷新兜底。
///
/// 「有没有待上传改动」不在这里判断：那是待上传账本的事，通过
/// `notePendingUploads(_:)` 送进来。两个信息分开之后，失败原因与账号原因不会被
/// 一次本机写入抹掉——它们比「等待上传」更该让人看到。
@MainActor
@Observable
public final class SyncStatusMonitor {
    public private(set) var status: SyncStatus = .idle(nil)
    /// 当前状态的来源，诊断页要显示它：事件通知 / 账号状态 / 本机写入。
    public private(set) var source = "尚未开始"
    /// 待上传账本里的对象个数。
    public private(set) var pendingCount = 0
    /// 上一次成功完成的事件结束时间。
    public private(set) var lastSyncedAt: Date?
    /// 上一次失败的事件。
    public private(set) var lastFailure: SyncEventOutcome?

    /// 每个事件的一句描述，Debug 下接到日志上，用来确认事件通知是否真的转发。
    public var onEvent: (@MainActor (String) -> Void)?
    /// 事件结束时回调。待上传账本在这里结账，回调里要把新的待上传数量
    /// 写回 `notePendingUploads(_:)`。
    public var onEventEnded: (@MainActor (SyncEventOutcome) -> Void)?

    private var observer: NSObjectProtocol?
    private var accountObserver: NSObjectProtocol?
    private let containerIdentifier: String?
    private var accountStatus: CloudAccountStatus
    private var waiters: [UUID: CheckedContinuation<SyncEventOutcome?, Never>] = [:]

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

    /// 待上传账本变化时调用。有改动显示「等待上传」，但失败、账号与正在跑的事件优先。
    public func notePendingUploads(_ count: Int) {
        pendingCount = count
        guard status != .disabled else { return }
        switch status {
        case .error, .unavailable, .syncing:
            // 原因比「等待上传」重要，不覆盖。事件结束后会按新的数量重算。
            return
        case .disabled, .idle, .pending:
            applyPendingState()
        }
    }

    /// 回到前台时调用。事件通知收不到时，这是唯一的重算入口。
    public func noteForeground() {
        guard status != .disabled else { return }
        if case .syncing = status {
            source = "回到前台"
            return
        }
        if case .error = status {
            source = "回到前台（上次失败）"
            return
        }
        applyPendingState(source: "回到前台")
    }

    /// 等下一个事件结束。超时返回 `nil`。
    ///
    /// 手动同步靠它给出「成功 / 失败 / 没有收到结果」，不再是按一下就没下文。
    public func nextEventEnd(within timeout: Duration) async -> SyncEventOutcome? {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiters[id] = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resumeWaiter(id, with: nil)
            }
        }
    }

    private func applyPendingState(source newSource: String? = nil) {
        if pendingCount > 0 {
            status = .pending
            source = newSource ?? "本机写入"
        } else if case .pending = status {
            status = .idle(lastSyncedAt)
            source = newSource ?? "上传完成"
        } else if let newSource {
            source = newSource
        }
    }

    private func resumeWaiter(_ id: UUID, with outcome: SyncEventOutcome?) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: outcome)
    }

    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        let phase = Self.phase(for: event.type)
        guard let endDate = event.endDate else {
            begin(phase: phase)
            return
        }
        finish(
            outcome: SyncEventOutcome(
                phase: phase,
                succeeded: event.succeeded,
                startedAt: event.startDate,
                endedAt: endDate,
                failureReason: event.error.map { SyncErrorText.message(for: $0) }
            )
        )
    }

    /// 事件开始。单独拆出来，测试可以直接调，不用造 Core Data 的事件对象（它不可得）。
    func begin(phase: SyncPhase) {
        status = .syncing(phase)
        source = "SYNC事件"
        onEvent?("开始 \(phase.rawValue)")
    }

    /// 事件结束。
    func finish(outcome: SyncEventOutcome) {
        // 先结账再定状态：账本清掉之后才谈得上「上传完成」。
        onEventEnded?(outcome)
        for id in Array(waiters.keys) {
            resumeWaiter(id, with: outcome)
        }

        if outcome.succeeded {
            lastSyncedAt = outcome.endedAt
            lastFailure = nil
            // 账号不可用压过「已同步 / 等待上传」：setup 事件在没有账号时也可能报成功，
            // 那时候说「等待上传」会让人以为只是还没轮到。
            switch Self.status(for: accountStatus) {
            case .unavailable, .disabled:
                status = Self.status(for: accountStatus)
                source = "账号状态"
            case .idle, .pending, .syncing, .error:
                status = pendingCount > 0 ? .pending : .idle(outcome.endedAt)
                source = "SYNC事件"
            }
            onEvent?("完成 \(outcome.phase.rawValue)")
        } else {
            let reason = outcome.failureReason ?? "未知原因"
            lastFailure = outcome
            status = .error(reason, outcome.endedAt)
            source = "SYNC事件"
            onEvent?("失败 \(outcome.phase.rawValue)：\(reason)")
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

/// 相对时间的中文说法，状态、失败原因与待上传清单共用一套。
public nonisolated enum SyncRelativeTime {
    /// 「刚刚」「3 分钟前」这类说法。一分钟内的都说「刚刚」：相对时间格式器
    /// 会把它写成「0 秒钟后」，读着别扭。
    public static func text(for date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 60 && date.timeIntervalSince(now) < 60 { return "刚刚" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

public extension SyncStatus {
    /// 界面显示的一句话。
    var displayText: String {
        switch self {
        case .disabled:
            return "仅保存在本机"
        case .unavailable(let reason):
            return "未连接 iCloud：\(reason)"
        case .idle(let date):
            guard let date else { return "已SYNC" }
            return "上次SYNC：\(SyncRelativeTime.text(for: date))"
        case .syncing(let phase):
            return "正在SYNC（\(phase.displayText)）"
        case .pending:
            return "等待上传"
        case .error(let reason, _):
            return "SYNC失败：\(reason)"
        }
    }

    /// 失败时间的一句话。失败原因单独显示时，用它补上「什么时候」。
    var failureAgeText: String? {
        guard case .error(_, let date) = self else { return nil }
        return SyncRelativeTime.text(for: date)
    }
}
