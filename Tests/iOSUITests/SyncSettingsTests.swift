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

    /// 设置页不该再有删数据的入口：删本机数据只发生在账号不一致的拦截页上。
    func testSettingsHasNoClearLocalData() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        // 演示数据在，首页能看到空间。
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "演示数据应该出现")

        openSettings(app)

        XCTAssertFalse(
            app.buttons["clear-local-data"].firstMatch.exists,
            "设置页不该再有「清空本机数据」"
        )
        XCTAssertFalse(
            app.buttons["清空本机数据"].firstMatch.exists,
            "设置页不该再有「清空本机数据」"
        )
    }

    /// 本机备份：设置里有入口，列表里选一份恢复要先确认，确认后暂存并提示重启。
    /// 重新打开应用时启动阶段执行恢复并提示结果。
    func testLocalBackupsListAndRestoreNeedsRestart() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "演示数据应该出现")
        app.terminate()

        // 第二次启动前会先留一份完整每日备份。
        app.launchArguments = ["-syncProfile", "local"]
        app.launch()
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "第二次启动应该读回本机数据")

        openSettings(app)
        let entry = app.descendants(matching: .any)["local-backups"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "设置页应该有本机备份入口")
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "iCloud 同步不是本机备份")
            ).firstMatch.exists,
            "设置页要说清楚 iCloud 同步不是本机备份"
        )
        entry.tap()

        let restoreButton = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "local-backup-restore-")
        ).firstMatch
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 10), "备份列表里应该有恢复按钮")
        restoreButton.tap()

        let confirm = app.alerts["恢复这份备份？"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "恢复前应该弹确认框")
        XCTAssertTrue(
            confirm.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "退出并重新打开应用")
            ).firstMatch.exists,
            "确认框要说清楚恢复后需要重启"
        )
        confirm.buttons["恢复"].tap()

        let stagedAlert = app.alerts["恢复已暂存"].firstMatch
        XCTAssertTrue(stagedAlert.waitForExistence(timeout: 10), "暂存后应该提示需要重启")
        stagedAlert.buttons["好"].tap()
        XCTAssertTrue(
            app.staticTexts["local-backup-restore-staged"].waitForExistence(timeout: 10),
            "列表里应该显示恢复请求已暂存"
        )

        app.terminate()
        app.launch()
        let restoredAlert = app.alerts["备份已恢复"].firstMatch
        XCTAssertTrue(restoredAlert.waitForExistence(timeout: 20), "下次启动应该执行恢复并提示")
        restoredAlert.buttons["好"].tap()
        XCTAssertTrue(app.staticTexts["工作"].waitForExistence(timeout: 20), "恢复后数据应该还在")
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
