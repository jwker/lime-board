import XCTest

/// 本机数据属于另一个 iCloud 账号时的拦截页。
///
/// 模拟器里没有 iCloud 账号，真实的账号不一致造不出来，所以用 `-fakeAccountMismatch`
/// 让应用按「不一致」处理。这里测的是界面与「切换到当前账号的数据」这条路，
/// 不是账号判断本身。
final class AccountGateTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testGateHidesOldAccountDataAndSwitches() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        // 先造一份本机数据：拦截页要证明它不会显示出来。
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "演示数据应该出现")
        app.terminate()

        app.launchArguments = ["-fakeAccountMismatch"]
        app.launch()

        let title = app.staticTexts["account-gate-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "应该出现拦截页")

        // 文案要说清楚：切换前会先给旧账号本机数据留备份，登回原账号还能恢复。
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "切换前会先给本机旧账号数据留一份备份")
            ).firstMatch.exists,
            "拦截页应该说明切换前会备份"
        )
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "设置 → 本机备份")
            ).firstMatch.exists,
            "拦截页应该说明登回原账号后从哪里恢复"
        )
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "点下去会先备份")
            ).firstMatch.exists,
            "按钮下方应该说明切换前会先备份"
        )

        // 旧账号的内容不显示，首页的入口也不在，没有可绕过的路。
        XCTAssertFalse(app.staticTexts["工作"].exists, "拦截页上不该看到旧账号的看板")
        XCTAssertFalse(
            app.descendants(matching: .any)["home-menu"].firstMatch.exists,
            "拦截页出现时不该能进首页菜单"
        )
        XCTAssertFalse(app.buttons["导出本机数据"].exists, "拦截页不该给导出")

        // 只有一条出路。
        let adopt = app.buttons["account-gate-adopt"].firstMatch
        XCTAssertTrue(adopt.exists, "拦截页要给出切换按钮")
        adopt.tap()

        // 切换之后本机那份已经删掉，落到当前账号的空库上。
        XCTAssertTrue(
            app.staticTexts["还没有空间"].waitForExistence(timeout: 20),
            "切换后应该落到当前账号的空库"
        )
        XCTAssertFalse(
            app.staticTexts["account-gate-title"].exists,
            "切换之后拦截页应该消失"
        )
    }
}
