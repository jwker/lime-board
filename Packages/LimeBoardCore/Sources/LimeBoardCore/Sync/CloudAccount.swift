import CloudKit
import Foundation

/// CloudKit 账号状态。只用于诊断页与归属检查，不参与数据读写。
public nonisolated enum CloudAccountStatus: Equatable, Sendable {
    /// 已登录，可以用私有库。
    case available
    /// 没登录 iCloud。容器仍能打开，本机读写正常。
    case noAccount
    /// 账号受限，例如家长控制。
    case restricted
    /// 系统暂时不可用，稍后重试。
    case temporarilyUnavailable
    /// 取不到状态。
    case undetermined
    /// 读取失败，附带原因。
    case failed(String)
    /// `local` 配置，不连 CloudKit。
    case notConfigured
    /// 当前配置本该SYNC，但以 `.none` 打开（降级或验证用）。
    case disabled

    /// 诊断页显示的中文。
    public var displayText: String {
        switch self {
        case .available: "已连接 iCloud"
        case .noAccount: "未登录 iCloud"
        case .restricted: "账号受限"
        case .temporarilyUnavailable: "iCloud 暂时不可用"
        case .undetermined: "无法确定账号状态"
        case .failed(let reason): "读取失败：\(reason)"
        case .notConfigured: "仅保存在本机"
        case .disabled: "SYNC已停用（本机数据）"
        }
    }
}

/// 账号状态与用户记录 ID 的读取。
///
/// 单元测试不调用这两个方法：构造 `CKContainer` 会启动 CloudKit 的后台机制，
/// 与其它测试并行时会让测试宿主随机中止（见 `CloudKitSchemaTests` 的说明）。
public nonisolated enum CloudAccount {
    public static func status(containerIdentifier: String) async -> CloudAccountStatus {
        let container = CKContainer(identifier: containerIdentifier)
        do {
            switch try await container.accountStatus() {
            case .available: return .available
            case .noAccount: return .noAccount
            case .restricted: return .restricted
            case .temporarilyUnavailable: return .temporarilyUnavailable
            case .couldNotDetermine: return .undetermined
            @unknown default: return .undetermined
            }
        } catch {
            return .failed(SyncErrorText.message(for: error))
        }
    }

    /// 当前登录账号的用户记录 ID。取不到时返回 `nil`，不抛错——归属检查失败不该挡住启动。
    public static func currentUserRecordID(containerIdentifier: String) async -> String? {
        let container = CKContainer(identifier: containerIdentifier)
        return try? await container.userRecordID().recordName
    }
}
