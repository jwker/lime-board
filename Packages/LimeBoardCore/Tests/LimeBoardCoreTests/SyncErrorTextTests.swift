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

    @Test("非 CloudKit 错误退回系统描述，不加猜测")
    func otherErrors() {
        struct Plain: Error {}
        #expect(SyncErrorText.message(for: Plain()).hasPrefix("SYNC失败："))
    }
}
