import Foundation

/// 同步开关的存放位置。
///
/// 开关存在 `UserDefaults` 里，跟着应用走，不跟SYNC配置走：`local` 配置本来就不连
/// CloudKit，开关对它没有意义。
public nonisolated enum SyncPreference {
    private static let key = "syncEnabled"
    private static let switchKey = "pendingAccountSwitch"

    /// 是否同步到 iCloud。没写过这个键时默认开。
    public static var isEnabled: Bool {
        get {
            guard UserDefaults.standard.object(forKey: key) != nil else { return true }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }

    /// 用户确认过「改用当前 iCloud 账号」。下次启动执行：先备份整库，再清空、换归属。
    ///
    /// 只记账不立即执行：清空是破坏性动作，执行时不能有容器正开着这个库。
    public static var pendingAccountSwitch: Bool {
        get { UserDefaults.standard.bool(forKey: switchKey) }
        set { UserDefaults.standard.set(newValue, forKey: switchKey) }
    }
}

/// 登录账号的显示文字。
///
/// CloudKit 不给 Apple ID 的邮箱，只给账号在这个容器里的用户记录 ID。显示状态加
/// ID 的前八位，够认出是不是同一个账号。
public nonisolated enum AccountIdentity {
    public static func text(status: CloudAccountStatus, userRecordID: String?) -> String {
        switch status {
        case .available:
            guard let id = userRecordID, !id.isEmpty else { return status.displayText }
            return "\(status.displayText) · 用户 \(id.prefix(8))"
        default:
            return status.displayText
        }
    }
}
