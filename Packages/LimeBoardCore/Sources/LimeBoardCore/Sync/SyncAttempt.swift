import Foundation

/// 「立即同步」这一次的结果。
///
/// 按钮原来按下去没有任何回应：发了通知就返回，成功失败都看不出来。现在这一次
/// 尝试有自己的状态，界面只看它，不用去猜。
public nonisolated enum SyncAttempt: Equatable, Sendable {
    /// 还没按过，或上一次的提示已经不需要了。
    case idle
    case running(Date)
    case succeeded(Date)
    case failed(reason: String, date: Date)
    /// 超时没等到任何事件结束。
    case noResult(Date)

    /// 按钮下面那一行字。`nil` 表示这一行不显示。
    public var displayText: String? {
        switch self {
        case .idle:
            nil
        case .running:
            "正在同步…"
        case .succeeded(let date):
            "已同步（\(SyncRelativeTime.text(for: date))）"
        case .failed(let reason, let date):
            "同步失败：\(reason)（\(SyncRelativeTime.text(for: date))）"
        case .noResult(let date):
            "没有收到同步结果（\(SyncRelativeTime.text(for: date))），可能未登录 iCloud 或没有网络"
        }
    }

    /// 是不是一次失败。界面用它决定文字的颜色与图标。
    public var isFailure: Bool {
        switch self {
        case .failed, .noResult: true
        case .idle, .running, .succeeded: false
        }
    }

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}
