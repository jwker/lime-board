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

    @Test("不连 CloudKit 时固定为「仅保存在本机」，本机写入不覆盖它")
    func disabledStaysDisabled() {
        let monitor = SyncStatusMonitor(accountStatus: .notConfigured)
        monitor.start(disabled: true)
        #expect(monitor.status == .disabled)
        #expect(monitor.source == "SYNC配置")

        monitor.noteLocalWrite()
        #expect(monitor.status == .disabled)
    }

    @Test("本机写入后显示等待上传，回到前台仍是等待上传")
    func localWriteBecomesPending() {
        let monitor = SyncStatusMonitor(accountStatus: .available)
        monitor.start(disabled: false)
        #expect(monitor.status == .idle(nil))

        monitor.noteLocalWrite()
        #expect(monitor.status == .pending)
        #expect(monitor.source == "本机写入")

        monitor.noteForeground()
        #expect(monitor.status == .pending)
        #expect(monitor.source == "回到前台")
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
}
