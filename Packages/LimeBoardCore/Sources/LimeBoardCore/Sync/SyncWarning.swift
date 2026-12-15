import Foundation

/// 同步与备份的告警判断。纯逻辑放这里，界面只负责显示。
public nonisolated enum SyncWarningLogic {
    /// 本机改动超过这个时间还没上传，就值得提醒。
    public static let stalePendingInterval: TimeInterval = 24 * 3600

    /// 账本里超过 24 小时还没上传的改动条数。
    public static func stalePendingCount(entries: [PendingUploadEntry], now: Date) -> Int {
        let cutoff = now.addingTimeInterval(-stalePendingInterval)
        return entries.filter { $0.changedAt < cutoff }.count
    }

    /// 首页/看板顶部要常驻显示的提醒。同步没生效或没有异常时返回 `nil`。
    public static func warningText(
        lastFailureReason: String?,
        pendingEntries: [PendingUploadEntry],
        syncActive: Bool,
        now: Date
    ) -> String? {
        guard syncActive else { return nil }
        if let lastFailureReason, !lastFailureReason.isEmpty {
            return "上次同步没有成功：\(lastFailureReason)。数据仍在本机，云端可能不是最新；可在设置里查看同步状态或立即同步。"
        }
        let stale = stalePendingCount(entries: pendingEntries, now: now)
        if stale > 0 {
            return "有 \(stale) 项本机改动超过 24 小时还没上传到 iCloud。请检查网络与 iCloud 登录状态，或在设置里点「立即同步」。本机数据都还在。"
        }
        return nil
    }
}
