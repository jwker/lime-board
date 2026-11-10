import XCTest

/// 跨列拖拽的验证：把第一列的一张卡片拖到第二列，用列头计数确认它换了列。
final class BoardDragTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testDragCardToAnotherColumn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "-openFirstBoard"]
        app.launch()

        let card = app.buttons["card-把「最近查看」的分区补上"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")

        let targetColumn = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(targetColumn.waitForExistence(timeout: 10), "第二列应该在屏幕上")

        let targetCount = app.staticTexts["count-进行中"]
        let sourceCount = app.staticTexts["count-要做"]

        // 拖拽手势偶发不生效（首次启动后动画未稳定、模拟器负载高），重试一次。
        for attempt in 1...2 where targetCount.label != "3" {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: targetColumn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.6
                )
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline && targetCount.label != "3" {
                usleep(200_000)
            }
            print("第 \(attempt) 次拖拽后：要做=\(sourceCount.label) 进行中=\(targetCount.label)")
        }

        XCTAssertEqual(targetCount.label, "3", "卡片应被拖进「进行中」")
        XCTAssertEqual(sourceCount.label, "1", "「要做」应少一张")
    }
}

/// 最小验证台里的拖拽：确认第一方容器拖拽 API 的用法本身是否正确。
final class HarnessDragTests: XCTestCase {
    func testDragInHarness() {
        let app = XCUIApplication()
        app.launchArguments = ["-dragHarness"]
        app.launch()

        let card = app.descendants(matching: .any)["harness-card-甲"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let target = app.descendants(matching: .any)["harness-column-右列"]
        XCTAssertTrue(target.exists)

        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let drop = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: drop, withVelocity: .slow, thenHoldForDuration: 0.5)

        let rightCount = app.staticTexts["harness-count-右列"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && rightCount.label != "右列 2" {
            usleep(200_000)
        }
        XCTAssertEqual(rightCount.label, "右列 2", "卡片应该被拖到右列")
    }
}
