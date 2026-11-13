import AppKit
import OSLog

private let pushLog = Logger(subsystem: "com.jwker.limeboard", category: "push")

/// 注册远程通知。macOS 的按键名与 iOS 不同，注册入口也不同。
final class PushAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        pushLog.notice("开始注册远程通知")
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(
        _ application: NSApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        pushLog.notice("远程通知注册成功")
    }

    func application(
        _ application: NSApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        pushLog.error("远程通知注册失败 \(error.localizedDescription, privacy: .public)")
    }
}
