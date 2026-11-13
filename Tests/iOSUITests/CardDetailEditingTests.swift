import XCTest

/// 卡片详情的标题是否可编辑。这条与SYNC无关，验的是输入框本身。
final class CardDetailEditingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testCardTitleCanBeEdited() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let card = app.buttons["card-把「最近查看」的分区补上"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")
        card.tap()

        let field = app.textFields["card-title-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "详情页应该有标题输入框")

        field.tap()
        field.typeText("X")
        XCTAssertTrue(
            (field.value as? String)?.contains("X") == true,
            "标题应该能吃进输入的字符，实际是 \(field.value ?? "nil")"
        )

        // 等两秒再看：如果草稿被重载冲掉，这里会退回去。
        sleep(2)
        let afterTyping = field.value as? String
        XCTAssertTrue(afterTyping?.contains("X") == true, "两秒后字符应该还在，实际是 \(afterTyping ?? "nil")")

        field.typeText(" ")
        sleep(1)
        let afterSpace = field.value as? String
        XCTAssertTrue(afterSpace?.contains("X") == true, "空格之后应保留，实际是 \(afterSpace ?? "nil")")
        XCTAssertNotEqual(afterSpace, afterTyping, "空格应该真的加进去，实际没变化：\(afterSpace ?? "nil")")

        // 删除也要生效：删掉刚加的空格，长度应变短。
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        sleep(1)
        let afterDelete = field.value as? String
        XCTAssertNotEqual(afterDelete, afterSpace, "删除键应该生效，实际没变化：\(afterDelete ?? "nil")")
    }
}
