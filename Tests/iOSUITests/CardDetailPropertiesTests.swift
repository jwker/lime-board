import XCTest

/// 卡片详情的属性弹层与编辑弹层。
///
/// 位置、标签、清单、到期日收在底部「ⓘ」打开的弹层里，各项再点「编辑」进一层。
final class CardDetailPropertiesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openCard(_ app: XCUIApplication) {
        let card = app.buttons["card-整理卡片详情页的字段"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")
        card.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["properties-button"].waitForExistence(timeout: 15),
            "详情页应该有属性按钮"
        )
    }

    func testPropertiesSheetListsAllFour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()
        openCard(app)

        app.descendants(matching: .any)["properties-button"].tap()
        for title in ["位置", "标签", "清单", "到期日"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "属性弹层里应该有「\(title)」")
        }
        XCTAssertTrue(app.buttons["编辑"].firstMatch.exists, "每一项右侧应该有编辑按钮")
    }

    func testLabelEditorAlwaysOffersCreatingLabel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()
        openCard(app)

        app.descendants(matching: .any)["properties-button"].tap()
        // 「标签」是第二项。
        app.buttons.matching(identifier: "编辑").element(boundBy: 1).tap()

        // 看板上一个标签都没有时，新建标签是唯一的出路，必须在。
        XCTAssertTrue(app.textFields["标签名"].waitForExistence(timeout: 8), "标签编辑里应该能新建标签")
        XCTAssertTrue(app.buttons["添加"].exists, "新建标签应该有添加按钮")
    }

    func testDescriptionAndCommentHaveMenus() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()
        openCard(app)

        XCTAssertTrue(
            app.descendants(matching: .any)["notes-menu"].waitForExistence(timeout: 10),
            "描述右上角应该有「⋯」菜单"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["comment-menu"].waitForExistence(timeout: 10),
            "评论右上角应该有「⋯」菜单"
        )

        // 评论的菜单里有编辑与删除。
        app.descendants(matching: .any)["comment-menu"].tap()
        XCTAssertTrue(app.buttons["编辑"].waitForExistence(timeout: 5), "评论菜单里应该有编辑")
        XCTAssertTrue(app.buttons["删除"].exists, "评论菜单里应该有删除")
    }
}
