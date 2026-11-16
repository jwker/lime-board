import CloudKit
import Foundation

/// CloudKit 错误到中文文案的映射。
///
/// 返回的是「原因」，不带"SYNC失败："前缀——前缀由显示这一句的地方加，否则会出现
/// "SYNC失败：SYNC失败（错误码 2）"这种叠字。
///
/// 界面不显示原始错误码，也不显示英文系统文案。分类依据见技术方案的 8.2：
/// 账号与配置类不重试，等用户或工程配置改变；瞬时类按退避重试；配额类只影响图片。
public nonisolated enum SyncErrorText {
    public static func message(for error: Error) -> String {
        guard let cloudError = error as? CKError else {
            return error.localizedDescription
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
        case .invalidArguments: return "服务端拒绝了这条记录，当前环境的 schema 可能没部署"
        case .partialFailure: return partialFailureMessage(cloudError)
        default: return "未识别的错误（错误码 \(cloudError.code.rawValue)）"
        }
    }

    /// 批量操作里只有部分记录失败时，取第一条具体错误来说明原因。
    ///
    /// 批量错误本身不带原因，原因在 `partialErrorsByItemID` 里。最常见的一种是当前
    /// 环境还没部署 schema：服务端会以「Cannot create new type ... in production
    /// schema」拒绝新记录，批量错误本身只是 `partialFailure`（错误码 2），单看它
    /// 没有信息量。这句要单独说清楚，否则界面上只剩一个错误码。
    private static func partialFailureMessage(_ error: CKError) -> String {
        guard let partial = error.partialErrorsByItemID?.values.first,
              let inner = partial as? CKError else {
            return "部分记录没有同步成功"
        }
        // 内层不会再是批量错误，避免递归。
        guard inner.code != .partialFailure else { return "部分记录没有同步成功" }
        if inner.code == .invalidArguments {
            return "当前环境的 schema 还没部署，新记录写不上去"
        }
        return "部分记录没有同步成功：\(message(for: inner))"
    }
}
