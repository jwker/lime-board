import Foundation
import Testing
@testable import LimeBoardCore

@Suite("SYNC状态")
@MainActor
struct SyncStatusTests {
    @Test("账号状态映射到SYNC状态")
    func accountStatusMapping() {
        #expect(SyncStatusMonitor.status(for: .available) == .idle(nil))
        #expect(SyncStatusMonitor.status(for: .notConfigured) == .disabled)
        #expect(SyncStatusMonitor.status(for: .disabled) == .disabled)
        #expect(SyncStatusMonitor.status(for: .noAccount) == .unavailable("未登录 iCloud"))
        #expect(SyncStatusMonitor.status(for: .restricted) == .unavailable("账号受限"))
        #expect(SyncStatusMonitor.status(for: .temporarilyUnavailable) == .unavailable("iCloud 暂时不可用"))
        #expect(SyncStatusMonitor.status(for: .failed("坏了")) == .unavailable("坏了"))
    }

    @Test("不连 CloudKit 时固定为「仅保存在本机」，待上传数量不覆盖它")
    func disabledStaysDisabled() {
        let monitor = SyncStatusMonitor(accountStatus: .notConfigured)
        monitor.start(disabled: true)
        #expect(monitor.status == .disabled)
        #expect(monitor.source == "SYNC配置")

        monitor.notePendingUploads(3)
        #expect(monitor.status == .disabled)
    }

    @Test("有未上传改动就显示等待上传，账本清空后回到已SYNC")
    func pendingFollowsLedger() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        #expect(monitor.status == .idle(nil))

        monitor.notePendingUploads(2)
        #expect(monitor.status == .pending)
        #expect(monitor.source == "本机写入")
        #expect(monitor.status.displayText == "等待上传")

        monitor.notePendingUploads(0)
        #expect(monitor.status == .idle(nil))
    }

    @Test("失败原因不会被下一次本机写入抹掉")
    func failureSurvivesLocalWrite() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        monitor.begin(phase: .export)
        #expect(monitor.status == .syncing(.export))

        let endedAt = Date(timeIntervalSince1970: 1_800_000_000)
        monitor.finish(outcome: SyncEventOutcome(
            phase: .export,
            succeeded: false,
            startedAt: endedAt.addingTimeInterval(-2),
            endedAt: endedAt,
            failureReason: "网络不可用"
        ))
        #expect(monitor.status == .error("网络不可用", endedAt))

        // 用户继续编辑：账本变了，但原因要留着。
        monitor.notePendingUploads(1)
        #expect(monitor.status == .error("网络不可用", endedAt))
        #expect(monitor.pendingCount == 1)
    }

    @Test("账号不可用时本机写入不覆盖账号原因")
    func unavailableSurvivesLocalWrite() {
        let monitor = SyncStatusMonitor(accountStatus: .noAccount)
        monitor.start(disabled: false)
        #expect(monitor.status == .unavailable("未登录 iCloud"))

        monitor.notePendingUploads(1)
        #expect(monitor.status == .unavailable("未登录 iCloud"))
    }

    @Test("导出成功后账本先结账，再决定是等待上传还是已SYNC")
    func successPrunesBeforeDeciding() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        monitor.notePendingUploads(2)
        #expect(monitor.status == .pending)

        let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let endedAt = startedAt.addingTimeInterval(3)
        // 结账回调里把新的数量写回去，和 AppModel 里的接法一致。
        monitor.onEventEnded = { _ in monitor.notePendingUploads(0) }
        monitor.begin(phase: .export)
        monitor.finish(outcome: SyncEventOutcome(
            phase: .export,
            succeeded: true,
            startedAt: startedAt,
            endedAt: endedAt
        ))

        #expect(monitor.status == .idle(endedAt))
        #expect(monitor.lastSyncedAt == endedAt)
        #expect(monitor.lastFailure == nil)
    }

    @Test("账号不可用时事件报成功也不显示等待上传")
    func successDoesNotHideUnavailableAccount() {
        let monitor = SyncStatusMonitor(accountStatus: .noAccount)
        monitor.start(disabled: false)
        monitor.notePendingUploads(3)
        #expect(monitor.status == .unavailable("未登录 iCloud"))

        let endedAt = Date(timeIntervalSince1970: 1_800_000_000)
        monitor.begin(phase: .setup)
        monitor.finish(outcome: SyncEventOutcome(
            phase: .setup,
            succeeded: true,
            startedAt: endedAt.addingTimeInterval(-1),
            endedAt: endedAt
        ))

        #expect(monitor.status == .unavailable("未登录 iCloud"))
        #expect(monitor.lastSyncedAt == endedAt)
    }

    @Test("回到前台：有待上传就是等待上传，没有就按上次结果")
    func foregroundKeepsPending() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)

        monitor.notePendingUploads(1)
        monitor.noteForeground()
        #expect(monitor.status == .pending)
        #expect(monitor.source == "回到前台")

        monitor.notePendingUploads(0)
        monitor.noteForeground()
        #expect(monitor.status == .idle(nil))
    }

    @Test("回到前台不抹掉失败原因")
    func foregroundKeepsFailure() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        let endedAt = Date(timeIntervalSince1970: 1_800_000_000)
        monitor.begin(phase: .import)
        monitor.finish(outcome: SyncEventOutcome(
            phase: .import,
            succeeded: false,
            startedAt: endedAt,
            endedAt: endedAt,
            failureReason: "服务器拒绝了请求，可能是 schema 不一致"
        ))

        monitor.noteForeground()
        #expect(monitor.status == .error("服务器拒绝了请求，可能是 schema 不一致", endedAt))
        #expect(monitor.source.contains("回到前台"))
    }

    @Test("手动同步等不到事件时超时返回 nil")
    func nextEventEndTimesOut() async {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        let outcome = await monitor.nextEventEnd(within: .milliseconds(50))
        #expect(outcome == nil)
    }

    @Test("手动同步等到事件结束时拿到结果")
    func nextEventEndResumes() async {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        let endedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let outcome = SyncEventOutcome(
            phase: .import,
            succeeded: true,
            startedAt: endedAt.addingTimeInterval(-1),
            endedAt: endedAt
        )
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            monitor.finish(outcome: outcome)
        }
        #expect(await monitor.nextEventEnd(within: .seconds(2)) == outcome)
    }

    @Test("六态都有中文文案")
    func displayTexts() {
        #expect(SyncStatus.disabled.displayText == "仅保存在本机")
        #expect(SyncStatus.unavailable("未登录 iCloud").displayText == "未连接 iCloud：未登录 iCloud")
        #expect(SyncStatus.idle(nil).displayText == "已SYNC")
        #expect(SyncStatus.idle(.now).displayText.hasPrefix("上次SYNC："))
        #expect(SyncStatus.syncing(.import).displayText == "正在SYNC（下载）")
        #expect(SyncStatus.syncing(.export).displayText == "正在SYNC（上传）")
        #expect(SyncStatus.pending.displayText == "等待上传")
        #expect(SyncStatus.error("网络不可用", .now).displayText == "SYNC失败：网络不可用")
    }

    @Test("一分钟内SYNC过显示「刚刚」，不显示「0 秒钟后」")
    func justSynced() {
        #expect(SyncStatus.idle(.now).displayText == "上次SYNC：刚刚")
        // 事件结束时间略微超前也按刚刚算。
        #expect(SyncStatus.idle(.now.addingTimeInterval(30)).displayText == "上次SYNC：刚刚")
        #expect(SyncStatus.idle(.now.addingTimeInterval(-300)).displayText.contains("分钟前"))
    }

    @Test("失败状态给出相对时间，成功状态不给")
    func failureAge() {
        #expect(SyncStatus.error("网络不可用", .now).failureAgeText == "刚刚")
        #expect(SyncStatus.idle(.now).failureAgeText == nil)
    }
}

@Suite("立即同步的结果")
struct SyncAttemptTests {
    @Test("四种结果各有文案，失败与超时标成失败")
    func texts() {
        #expect(SyncAttempt.idle.displayText == nil)
        #expect(SyncAttempt.running(.now).displayText == "正在同步…")
        #expect(SyncAttempt.succeeded(.now).displayText?.hasPrefix("已同步") == true)
        #expect(SyncAttempt.succeeded(.now).isFailure == false)
        #expect(SyncAttempt.failed(reason: "网络不可用", date: .now).displayText?.contains("网络不可用") == true)
        #expect(SyncAttempt.failed(reason: "网络不可用", date: .now).isFailure)
        #expect(SyncAttempt.noResult(.now).displayText?.contains("没有收到同步结果") == true)
        #expect(SyncAttempt.noResult(.now).isFailure)
        #expect(SyncAttempt.running(.now).isRunning)
    }
}
