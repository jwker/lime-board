import Foundation
import Testing
@testable import LimeBoardCore

@Suite("同步开关与账号")
struct SyncPreferenceTests {
    @Test("开关默认是开的")
    func defaultsToEnabled() {
        // 没写过这个键时是开的。测试里先写一个确定的值再删掉，避免受机器上的
        // 真实设置影响。
        let key = "syncEnabled"
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: key)
        defer {
            if let original {
                defaults.set(original, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        defaults.removeObject(forKey: key)
        #expect(SyncPreference.isEnabled)

        defaults.set(false, forKey: key)
        #expect(SyncPreference.isEnabled == false)

        defaults.set(true, forKey: key)
        #expect(SyncPreference.isEnabled)
    }

    @Test("账号文字带状态与用户记录 ID")
    func accountText() {
        #expect(AccountIdentity.text(status: .available, userRecordID: "9D82DBF7-1111-2222-3333-444455556666")
            == "已连接 iCloud · 用户 9D82DBF7")
        #expect(AccountIdentity.text(status: .available, userRecordID: nil) == "已连接 iCloud")
        #expect(AccountIdentity.text(status: .noAccount, userRecordID: "9D82DBF7") == "未登录 iCloud")
        #expect(AccountIdentity.text(status: .restricted, userRecordID: nil) == "账号受限")
    }
}
