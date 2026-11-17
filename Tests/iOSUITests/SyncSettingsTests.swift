import XCTest

/// 设置页里的同步控制：账号、同步开关与立即同步。
///
/// 这组用 `local` 配置跑：不连云端，测的是界面与交互，不是同步本身。
final class SyncSettingsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 打开设置页：首页右上角的菜单里有「设置…」。
    private func openSettings(_ app: XCUIApplication) {
        let menu = app.descendants(matching: .any)["home-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "首页应该有更多菜单")
        menu.tap()
        let item = app.buttons["设置…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "菜单里应该有「设置…」")
        item.tap()
    }

    func testSettingsShowsAccountAndSyncControls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo"]
        app.launch()

        openSettings(app)

        // 账号那一行：给的是状态，没有 iCloud 账号时是「仅保存在本机」。
        let account = app.staticTexts["账号"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "设置页应该有账号那一行")

        // 同步开关与立即同步：local 配置不连云端，理论上不显示这两项。
        XCTAssertFalse(
            app.switches.firstMatch.exists,
            "local 配置不连云端，不该显示同步开关"
        )
    }

    /// 清空本机数据：确认框要出现，确认后首页变空。
    func testClearLocalData() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        // 演示数据在，首页能看到空间。
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "演示数据应该出现")

        openSettings(app)

        let clear = app.buttons["clear-local-data"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 10), "应该有「清空本机数据」按钮")
        clear.tap()

        // 二次确认：这一步删的是用户自己的数据。
        let confirm = app.buttons["清空"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "应该有确认框")
        confirm.tap()

        // 数据没了，首页回到空状态。
        XCTAssertTrue(
            app.staticTexts["还没有空间"].waitForExistence(timeout: 10),
            "清空后首页应该是空状态"
        )
    }

    func testSyncControlsAppearForCloudProfile() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        openSettings(app)

        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "连云端的构建应该有同步开关")

        let syncNow = app.buttons["sync-now"].firstMatch
        XCTAssertTrue(syncNow.exists, "应该有「立即同步」按钮")

        // 开关切一下：改动立即保存，页面上要说明下次启动才生效。
        // 点开关靠右那一半：点整行只是把行选中，不会改开关的值。
        let switchRight = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        switchRight.tap()

        let note = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "下次启动")
        ).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "改了开关要说清楚下次启动生效")

        // 改回去：偏好是存着的，测试不该把下一轮跑歪。
        switchRight.tap()
        XCTAssertTrue(
            note.waitForNonExistence(timeout: 5),
            "改回原值之后不该再提示下次启动"
        )
    }
}
