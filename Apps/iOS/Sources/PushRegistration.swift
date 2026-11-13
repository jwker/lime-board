import OSLog
import UIKit

private let pushLog = Logger(subsystem: "com.jwker.limeboard", category: "push")

/// 注册远程通知。推送只负责唤醒，不负责正确性：注册失败时SYNC退化为
/// 「前台或本机写入时触发」，数据仍然一致，只是延迟变长（设计文档 8.2）。
final class PushAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        pushLog.notice("开始注册远程通知")
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        pushLog.notice("远程通知注册成功")
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        pushLog.error("远程通知注册失败 \(error.localizedDescription, privacy: .public)")
    }
}
