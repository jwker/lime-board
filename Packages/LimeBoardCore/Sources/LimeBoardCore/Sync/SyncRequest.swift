import CoreData
import Foundation

/// 请 CloudKit 的镜像立刻同步一次。
///
/// Core Data 的镜像在三种时候会拉远端变化：应用回到前台、收到推送通知、本机导出
/// 结束之后。「立即同步」要的是"现在"，所以发一个"远端有变化"的通知——那是镜像
/// 监听的信号，收到它就会去拉一次远端记录。
public nonisolated enum SyncRequest {
    /// 请镜像拉一次远端变化。
    public static func requestRemoteChange() {
        NotificationCenter.default.post(name: .NSPersistentStoreRemoteChange, object: nil)
    }
}
