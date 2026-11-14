import CloudKit
import Foundation

/// 上传失败后怎么办。
public nonisolated enum MediaUploadDecision: Equatable, Sendable {
    /// 退避这么多秒后重试。
    case retry(after: TimeInterval)
    /// 这批太大，拆小再试。
    case splitBatch
    /// 不再重试，理由给界面看。
    case stop(reason: String)
    /// 这一条先放着，等下一次扫描再试。
    case giveUp
}

/// 上传失败后的处理，按 CloudKit 的错误分类走。
///
/// 分类见 `docs/cloudkit-sync-design.md` 8.2：账号与配置类不重试，
/// 瞬时类按 `CKErrorRetryAfterKey` 退避，限流类拆批，配额类直接提示。
public nonisolated enum MediaUploadPolicy {
    /// 一批最多传几张。拆批时这个数会变小。
    public static let defaultBatchSize = 20
    /// 单条最多重试几次，超过就等下一次扫描。
    public static let defaultMaxAttempts = 5
    /// 退避的上限。
    public static let maximumDelay: TimeInterval = 300

    public static func decision(
        for error: Error,
        attempt: Int,
        maxAttempts: Int = defaultMaxAttempts
    ) -> MediaUploadDecision {
        guard let ckError = error as? CKError else {
            return attempt >= maxAttempts ? .giveUp : .retry(after: retryDelay(for: error, attempt: attempt))
        }
        switch ckError.code {
        case .quotaExceeded:
            return .stop(reason: "iCloud 空间不足，图片暂时传不上去")
        case .limitExceeded:
            return .splitBatch
        case .requestRateLimited, .serviceUnavailable, .zoneBusy, .networkUnavailable, .networkFailure:
            return attempt >= maxAttempts
                ? .giveUp
                : .retry(after: retryDelay(for: error, attempt: attempt))
        default:
            return attempt >= maxAttempts ? .giveUp : .retry(after: retryDelay(for: error, attempt: attempt))
        }
    }

    /// 退避秒数：错误里带了 `CKErrorRetryAfterKey` 就用它，否则按次数翻倍。
    public static func retryDelay(for error: Error, attempt: Int) -> TimeInterval {
        if let ckError = error as? CKError,
           let seconds = ckError.userInfo[CKErrorRetryAfterKey] as? TimeInterval {
            return max(0, seconds)
        }
        return min(pow(2, Double(max(0, attempt))) * 2, maximumDelay)
    }

    /// 拆批后这批多少张。拆一次减半，最少一张。
    public static func batchSize(for attempt: Int, base: Int = defaultBatchSize) -> Int {
        max(1, base >> max(0, attempt))
    }
}
