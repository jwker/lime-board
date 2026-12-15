import Foundation
import Testing
@testable import LimeBoardCore

@Suite("同步告警")
struct SyncWarningTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("上次导出失败时显示告警")
    func failureShowsWarning() {
        let text = SyncWarningLogic.warningText(
            lastFailureReason: "网络断开",
            pendingEntries: [],
            syncActive: true,
            now: now
        )
        #expect(text?.contains("上次同步没有成功") == true)
        #expect(text?.contains("网络断开") == true)
    }

    @Test("超过 24 小时没上传的改动显示告警")
    func stalePendingShowsWarning() {
        let entries = [
            PendingUploadEntry(kind: .card, id: UUID(), changedAt: now.addingTimeInterval(-25 * 3600), isDeletion: false),
            PendingUploadEntry(kind: .card, id: UUID(), changedAt: now.addingTimeInterval(-3600), isDeletion: false)
        ]
        let stale = SyncWarningLogic.stalePendingCount(entries: entries, now: now)
        #expect(stale == 1)
        let text = SyncWarningLogic.warningText(
            lastFailureReason: nil,
            pendingEntries: entries,
            syncActive: true,
            now: now
        )
        #expect(text?.contains("超过 24 小时") == true)
    }

    @Test("没有异常或同步没生效时不告警")
    func quietWhenHealthy() {
        #expect(SyncWarningLogic.warningText(
            lastFailureReason: nil,
            pendingEntries: [],
            syncActive: true,
            now: now
        ) == nil)
        #expect(SyncWarningLogic.warningText(
            lastFailureReason: "网络断开",
            pendingEntries: [],
            syncActive: false,
            now: now
        ) == nil)
    }
}
