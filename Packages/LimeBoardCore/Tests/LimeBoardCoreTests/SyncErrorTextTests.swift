import CloudKit
import Foundation
import Testing
@testable import LimeBoardCore

@Suite("SYNC错误文案")
struct SyncErrorTextTests {
    @Test("账号与配置类错误有明确文案")
    func accountAndConfigurationErrors() {
        #expect(SyncErrorText.message(for: CKError(.notAuthenticated)) == "未登录 iCloud")
        #expect(SyncErrorText.message(for: CKError(.badContainer)) == "容器或签名配置错误")
        #expect(SyncErrorText.message(for: CKError(.missingEntitlement)) == "容器或签名配置错误")
        #expect(SyncErrorText.message(for: CKError(.quotaExceeded)) == "iCloud 空间不足")
    }

    @Test("瞬时与限流类错误给出稍后重试的说法")
    func transientErrors() {
        #expect(SyncErrorText.message(for: CKError(.networkUnavailable)) == "网络不可用")
        #expect(SyncErrorText.message(for: CKError(.requestRateLimited)) == "请求过于频繁，稍后重试")
        #expect(SyncErrorText.message(for: CKError(.serviceUnavailable)) == "iCloud 暂时不可用，稍后重试")
        #expect(SyncErrorText.message(for: CKError(.limitExceeded)) == "一次处理的数据过多，将拆批重试")
    }

    @Test("没有映射的错误码带出原始码，不吞掉信息")
    func unknownCodeKeepsNumber() {
        let message = SyncErrorText.message(for: CKError(.internalError))
        #expect(message.contains("\(CKError.Code.internalError.rawValue)"))
    }

    @Test("文案里不自带 SYNC失败 前缀，避免叠字")
    func noDuplicatedPrefix() {
        struct Plain: Error {}
        #expect(!SyncErrorText.message(for: CKError(.internalError)).hasPrefix("SYNC失败"))
        #expect(!SyncErrorText.message(for: Plain()).hasPrefix("SYNC失败"))
    }

    @Test("批量失败说清是 schema 没部署，而不是只给一个错误码")
    func partialFailureExplainsSchema() {
        let inner = CKError(.invalidArguments)
        let batch = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: ["r1": inner]])
        #expect(SyncErrorText.message(for: batch) == "当前环境的 schema 还没部署，新记录写不上去")
    }

    @Test("批量失败里是别的错误时带上内层文案")
    func partialFailureKeepsInnerReason() {
        let inner = CKError(.notAuthenticated)
        let batch = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: ["r1": inner]])
        #expect(SyncErrorText.message(for: batch) == "部分记录没有同步成功：未登录 iCloud")
    }

    @Test("批量失败但没有具体错误时也给一句人话")
    func partialFailureWithoutDetails() {
        #expect(SyncErrorText.message(for: CKError(.partialFailure)) == "部分记录没有同步成功")
    }

    @Test("非 CloudKit 错误退回系统描述，不加猜测")
    func otherErrors() {
        struct Plain: Error {}
        #expect(SyncErrorText.message(for: Plain()).isEmpty == false)
    }
}
