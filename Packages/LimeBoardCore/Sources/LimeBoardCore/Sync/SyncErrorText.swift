import CloudKit
import Foundation

/// CloudKit 错误到中文文案的映射。
///
/// 界面不显示原始错误码，也不显示英文系统文案。分类依据见技术方案的 8.2：
/// 账号与配置类不重试，等用户或工程配置改变；瞬时类按退避重试；配额类只影响图片。
public nonisolated enum SyncErrorText {
    public static func message(for error: Error) -> String {
        guard let cloudError = error as? CKError else {
            return "SYNC失败：\(error.localizedDescription)"
        }
        switch cloudError.code {
        case .notAuthenticated: return "未登录 iCloud"
        case .quotaExceeded: return "iCloud 空间不足"
        case .networkUnavailable, .networkFailure: return "网络不可用"
        case .badContainer, .missingEntitlement: return "容器或签名配置错误"
        case .serverRejectedRequest: return "服务器拒绝了请求，可能是 schema 不一致"
        case .requestRateLimited: return "请求过于频繁，稍后重试"
        case .serviceUnavailable, .zoneBusy: return "iCloud 暂时不可用，稍后重试"
        case .limitExceeded: return "一次处理的数据过多，将拆批重试"
        case .unknownItem: return "记录不存在"
        case .permissionFailure: return "没有权限"
        default: return "SYNC失败（错误码 \(cloudError.code.rawValue)）"
        }
    }
}
