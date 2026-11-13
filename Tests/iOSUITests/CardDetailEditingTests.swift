import XCTest

/// 卡片详情的标题是否可编辑。这条与SYNC无关，验的是输入框本身。
final class CardDetailEditingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testCardTitleCanBeEdited() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "-openFirstBoard"]
        app.launch()

        let card = app.buttons["card-把「最近查看」的分区补上"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")
        card.tap()

        let field = app.textFields["card-title-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "详情页应该有标题输入框")

        field.tap()
        field.typeText("X")
        XCTAssertTrue(
            (field.value as? String)?.hasSuffix("X") == true,
            "标题应该能吃进输入的字符，实际是 \(field.value ?? "nil")"
        )

        // 删除也要生效。
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(
            (field.value as? String)?.hasSuffix("X") == true,
            "删除键应该生效，实际是 \(field.value ?? "nil")"
        )
    }
}
