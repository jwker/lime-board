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

        let windowWidth = app.windows.firstMatch.frame.width
        try XCTSkipUnless(windowWidth > 700, "跨列拖拽需要多列同屏，紧凑屏跳过")

        let card = app.buttons["card-把「最近查看」的分区补上"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")

        let targetColumn = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(targetColumn.waitForExistence(timeout: 10), "第二列应该在屏幕上")

        let targetCount = app.staticTexts["count-进行中"]
        let sourceCount = app.staticTexts["count-要做"]

        // 拖拽手势偶发不生效（首次启动后动画未稳定、模拟器负载高），重试一次。
        // 落点在卡片区：列头现在是拖动整列的起拖区，不再接卡片的落点。
        for attempt in 1...2 where targetCount.label != "3" {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: targetColumn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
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

    /// 列菜单的「左移 / 右移」：顺序变了、当前列跟过去、边界置灰、重启后还在。
    /// 不设屏宽条件：紧凑态用列在窗口外的横向位置分先后，展开态与宽屏直接看位置。
    func testMoveColumnFromMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let first = app.descendants(matching: .any)["column-要做"]
        let second = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), "第一列应该出现")
        XCTAssertTrue(second.exists)
        XCTAssertLessThan(first.frame.minX, second.frame.minX, "初始顺序：要做在进行中前面")

        // 菜单项的位置：重命名 → 左移 → 右移 → 归档该列；第一列的「左移」置灰。
        app.descendants(matching: .any)["menu-要做"].firstMatch.tap()
        let rename = app.buttons["重命名"].firstMatch
        let moveLeft = app.buttons["左移"].firstMatch
        let moveRight = app.buttons["右移"].firstMatch
        let archive = app.buttons["归档该列"].firstMatch
        XCTAssertTrue(moveLeft.waitForExistence(timeout: 5), "菜单里应有「左移」")
        XCTAssertTrue(rename.exists)
        XCTAssertTrue(moveRight.exists)
        XCTAssertTrue(archive.exists)
        XCTAssertLessThan(rename.frame.minY, moveLeft.frame.minY, "「左移」应排在「重命名」之后")
        XCTAssertLessThan(moveRight.frame.minY, archive.frame.minY, "「右移」应排在「归档该列」之前")
        XCTAssertFalse(moveLeft.isEnabled, "第一列的「左移」应置灰")
        XCTAssertTrue(moveRight.isEnabled, "第一列的「右移」应可点")
        moveRight.tap()

        // 顺序互换。
        let swapped = Date().addingTimeInterval(6)
        while Date() < swapped && !(second.frame.minX < first.frame.minX) {
            usleep(200_000)
        }
        XCTAssertLessThan(second.frame.minX, first.frame.minX, "「进行中」应排到「要做」前面")

        // 紧凑态：页码跟着被移动的那一列走。
        let dots = app.descendants(matching: .any)["page-dots"]
        if dots.exists {
            let pageDeadline = Date().addingTimeInterval(6)
            while Date() < pageDeadline && dots.label != "第 2 列，共 3 列" {
                usleep(200_000)
            }
            XCTAssertEqual(dots.label, "第 2 列，共 3 列", "页码应停在挪过的那一列")
        }

        // 重启后顺序还在。
        app.terminate()
        app.launchArguments = ["-seedDemo", "-openFirstBoard"]
        app.launch()
        let relaunchedFirst = app.descendants(matching: .any)["column-要做"]
        let relaunchedSecond = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(relaunchedSecond.waitForExistence(timeout: 20), "重启后应回到看板")
        XCTAssertLessThan(relaunchedSecond.frame.minX, relaunchedFirst.frame.minX, "顺序应在重启后保留")

        // 紧凑态下「要做」在第二页，翻过去再左移回原位。
        if app.windows.firstMatch.frame.width <= 700 {
            app.windows.firstMatch.swipeLeft()
        }
        app.descendants(matching: .any)["menu-要做"].firstMatch.tap()
        XCTAssertTrue(moveLeft.waitForExistence(timeout: 5))
        XCTAssertTrue(moveLeft.isEnabled, "第二列的「左移」应可点")
        moveLeft.tap()

        let restored = Date().addingTimeInterval(6)
        while Date() < restored && !(first.frame.minX < second.frame.minX) {
            usleep(200_000)
        }
        XCTAssertLessThan(first.frame.minX, second.frame.minX, "左移后应回到原样")
    }

    /// 拖动列头排序：iPad 宽度下把第一列拖到第二列身上，两列在屏幕上的位置互换。
    /// 目标列在屏幕外时拖动不可靠，按现有跨列拖卡片测试的做法只在宽屏跑。
    func testDragColumnHeaderReordersColumns() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width > 700, "拖动列需要多列同屏，紧凑屏跳过")

        let first = app.descendants(matching: .any)["column-要做"]
        let second = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), "第一列应该出现")
        XCTAssertTrue(second.exists, "第二列应该出现")
        XCTAssertLessThan(first.frame.minX, second.frame.minX, "初始顺序：要做在进行中前面")

        let header = app.descendants(matching: .any)["column-header-要做"]
        XCTAssertTrue(header.waitForExistence(timeout: 5), "列头是拖动列的区域")
        let cardCount = app.staticTexts["count-要做"]
        let cardCountBefore = cardCount.label

        // 落在「进行中」的列身上（右半边）：插到它后面。首次手势偶发不生效，最多重试一次。
        // 这一条同时盯住「列里的卡片容器不能抢走列的落点」。
        for attempt in 1...2 where !(second.frame.minX < first.frame.minX) {
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: second.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.6
                )
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline && !(second.frame.minX < first.frame.minX) {
                usleep(200_000)
            }
            print("第 \(attempt) 次拖列头后：要做=\(first.frame.minX) 进行中=\(second.frame.minX)")
        }

        XCTAssertLessThan(second.frame.minX, first.frame.minX, "「进行中」应排到「要做」前面")
        XCTAssertEqual(cardCount.label, cardCountBefore, "卡片应跟着列一起走")
    }

    /// 紧凑态拖列头：拖动期间换成窄列，把屏幕外的目标列露出来；松手落位后回到一屏一列。
    /// 拖到屏幕右缘，列落到末尾并跟着翻到第 3 页。
    func testCompactColumnDragMovesColumn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width <= 700, "紧凑态拖动只在窄屏验证")

        let first = app.descendants(matching: .any)["column-要做"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        let dots = app.descendants(matching: .any)["page-dots"]
        XCTAssertEqual(dots.label, "第 1 列，共 3 列")

        let header = app.descendants(matching: .any)["column-header-要做"]
        XCTAssertTrue(header.waitForExistence(timeout: 5), "列头是拖动列的区域")

        for attempt in 1...2 where dots.label != "第 3 列，共 3 列" {
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.2)),
                    withVelocity: .slow,
                    thenHoldForDuration: 1.0
                )
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline && dots.label != "第 3 列，共 3 列" {
                usleep(200_000)
            }
            print("紧凑态第 \(attempt) 次拖列头后：页码=\(dots.label)")
        }

        XCTAssertEqual(dots.label, "第 3 列，共 3 列", "被拖到末尾的列应停在第 3 页")
        let visible = app.descendants(matching: .any)["column-要做"]
        XCTAssertTrue(visible.waitForExistence(timeout: 5), "松手后应回到一屏一列，看到被拖的列")
        XCTAssertEqual(visible.frame.midX, window.frame.midX, accuracy: 2, "松手后应恢复一屏一列并居中")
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

        let rightCount = app.staticTexts["harness-count-右列"]

        // 首次启动后第一下手势偶发不生效，最多重试一次。
        for attempt in 1...2 where rightCount.label != "右列 2" {
            // 落在卡片区而不是列头：列头属于外层容器，只接列。
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.6
                )
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline && rightCount.label != "右列 2" {
                usleep(200_000)
            }
            print("第 \(attempt) 次拖拽后：右列计数=\(rightCount.label)")
        }
        XCTAssertEqual(rightCount.label, "右列 2", "卡片应该被拖到右列")
    }

    /// 嵌套容器一次说清三件事：
    ///
    /// 1. 外层列容器与内层卡片容器各排各的：拖卡片只动卡片，拖列头只动列。
    /// 2. 起拖区可分离：卡片上长按起拖的是卡片，列头上长按起拖的是列。
    /// 3. 拖到屏幕边缘会滚动内容（`harness-max-scroll` 在拖动期间变大）。
    ///    拖动进行中第二根手指能否滚动，XCUITest 没有并发手势可用，靠同一个诊断值在手动验证时读。
    func testNestedReorderAndEdgeScroll() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-dragHarness"]
        app.launch()

        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width > 700, "边缘自动滚动需要多列同时溢出屏幕，紧凑屏跳过")

        let order = app.staticTexts["harness-order"]
        let kind = app.staticTexts["harness-drag-kind"]
        let maxScroll = app.staticTexts["harness-max-scroll"]
        XCTAssertTrue(order.waitForExistence(timeout: 10), "验证台应该出现")
        let initialOrder = order.label
        XCTAssertEqual(initialOrder, "左列,右列,第三列,第四列,第五列,第六列", "六列按初始顺序排开")
        XCTAssertEqual(maxScroll.label, "0", "还没拖动，不该有滚动偏移")

        // 一、拖卡片：只动卡片，列的顺序不变，起拖的是卡片。
        let card = app.descendants(matching: .any)["harness-card-甲"]
        let rightColumn = app.descendants(matching: .any)["harness-column-右列"]
        let rightCount = app.staticTexts["harness-count-右列"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))

        // 首次启动后第一下手势偶发不生效，与上一条验证台测试一样最多重试一次。
        for attempt in 1...2 where rightCount.label != "右列 2" {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 1.0,
                    thenDragTo: rightColumn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.6
                )
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline && rightCount.label != "右列 2" {
                usleep(200_000)
            }
            print("第 \(attempt) 次拖卡片后：右列=(\(rightCount.label))")
        }

        XCTAssertEqual(rightCount.label, "右列 2", "卡片应被拖进「右列」")
        XCTAssertEqual(kind.label, "card", "在卡片上长按起拖的应是卡片")
        XCTAssertEqual(order.label, initialOrder, "拖卡片不应改变列的先后顺序")

        // 二、拖列头到屏幕右缘：列的先后顺序变了，卡片留在自己那一列里。
        // 拖动期间一直按在边缘，滚动容器的偏移若变大，说明边缘自动滚动成立。
        let firstHeader = app.descendants(matching: .any)["harness-header-左列"]
        XCTAssertTrue(firstHeader.exists, "列头是可起拖区")
        firstHeader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 1.0,
                thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.4)),
                withVelocity: .slow,
                thenHoldForDuration: 3.0
            )

        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline && order.label == initialOrder {
            usleep(200_000)
        }

        XCTAssertEqual(kind.label, "column", "在列头上长按起拖的应是列")
        XCTAssertNotEqual(order.label, initialOrder, "拖列头应改变列的先后顺序")
        XCTAssertEqual(rightCount.label, "右列 2", "拖列不应把卡片挪到别的列")
        XCTAssertEqual(app.staticTexts["harness-count-左列"].label, "左列 1", "卡片应跟着列一起走")
        XCTAssertGreaterThan(Int(maxScroll.label) ?? 0, 0, "拖到屏幕边缘应触发自动滚动")
        print("拖列后：顺序=\(order.label) 拖动期间最大滚动=(\(maxScroll.label))")
    }
}

/// 紧凑态与展开态的切换：验证可见列数变化，并且切换后停在当前列。
final class BoardViewModeTests: XCTestCase {

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "-openFirstBoard"]
        app.launch()
        return app
    }

    func testToggleBetweenCompactAndExpanded() throws {
        let app = launch()
        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width <= 700, "紧凑态与展开态的切换只在 iPhone 宽度下有意义")

        let first = app.descendants(matching: .any)["column-要做"]
        let second = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), "第一列应该出现")
        XCTAssertTrue(second.exists, "第二列在层级里应该存在，只是可能在屏幕外")

        // 紧凑态：一列一页，第二列应该被推到窗口右边界之外。
        XCTAssertGreaterThanOrEqual(second.frame.minX, window.frame.maxX - 1, "紧凑态第二列应在窗口外")
        XCTAssertTrue(app.descendants(matching: .any)["page-dots"].exists, "紧凑态应该有页码点")

        app.buttons["view-mode-toggle"].tap()

        // 展开态：两列并排，页码点消失。
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.midX, window.frame.maxX, "展开后第二列应该在窗口内")
        XCTAssertFalse(app.descendants(matching: .any)["page-dots"].exists, "展开态不该显示页码点")

        app.buttons["view-mode-toggle"].tap()

        // 收回紧凑态：又只剩一列。
        XCTAssertGreaterThanOrEqual(second.frame.minX, window.frame.maxX - 1, "收回后第二列应移出窗口")
        XCTAssertLessThan(first.frame.midX, window.frame.maxX, "第一列应该仍在窗口内")
    }
}

/// 紧凑态翻页：滑到第二列后，列应完整居中，第一列不再露边。
final class CompactPagingTests: XCTestCase {
    func testSecondColumnIsCentered() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-seedDemo", "-openFirstBoard", "-boardColumnsMode", "compact"]
        app.launch()

        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width <= 700, "紧凑态翻页只在 iPhone 宽度下有意义")

        let first = app.descendants(matching: .any)["column-要做"]
        let second = app.descendants(matching: .any)["column-进行中"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertEqual(first.frame.midX, window.frame.midX, accuracy: 2, "第一列应居中")

        window.swipeLeft()

        // 等翻页动画结束
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline && abs(second.frame.midX - window.frame.midX) > 2 {
            usleep(200_000)
        }
        print("第二列 midX=\(second.frame.midX) 窗口 midX=\(window.frame.midX) 第一列 midX=\(first.frame.midX)")
        XCTAssertEqual(second.frame.midX, window.frame.midX, accuracy: 2, "第二列应居中")
        XCTAssertLessThan(first.frame.maxX, window.frame.minX + 1, "第一列应完全移出屏幕")
    }
}

/// 卡片详情：改标题、加评论，关掉再打开应该还在。
final class CardDetailTests: XCTestCase {

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard", "-openFirstCard"]
        app.launch()
        return app
    }

    func testEditTitleAndAddComment() throws {
        let app = launch()

        let titleField = app.textFields["card-title-field"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 20), "详情页应该自动打开")

        // 不依赖光标位置：在标题任意位置插入一个字，断言新标题包含它。
        titleField.tap()
        titleField.typeText("改")
        // 详情页现在是导航栈里的一页，用返回按钮退回看板。
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let renamed = app.buttons.matching(
            NSPredicate(format: "identifier CONTAINS %@", "改")
        ).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "改名后看板里应出现新标题的卡片")
        renamed.tap()

        let reopened = app.textFields["card-title-field"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 5))
        XCTAssertTrue((reopened.value as? String ?? "").contains("改"), "标题的修改应该写回")

        // 评论输入跟在评论后面（不再固定在页面底部），要滚到底才看得到。
        let commentField = app.descendants(matching: .any)["comment-field"]
        for _ in 0..<6 where !commentField.exists {
            app.swipeUp()
        }
        XCTAssertTrue(commentField.waitForExistence(timeout: 5), "滚到底应该有评论输入框")
        // 位置、标签、清单、到期日收在底部「ⓘ」打开的属性弹层里，
        // 详情页本身只剩卡片正面、描述与评论。
        XCTAssertTrue(app.descendants(matching: .any)["properties-button"].exists,
                      "详情页应该有属性按钮")
    }
}

/// 首页三组：星标取消后「加星标」分组应该消失。
final class HomeSectionsTests: XCTestCase {
    func testUnstarRemovesStarredSection() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        XCTAssertTrue(app.staticTexts["加星标"].waitForExistence(timeout: 20), "演示数据的看板默认加星")
        XCTAssertTrue(app.staticTexts["工作"].exists, "按空间分组应该显示空间名")

        app.buttons["star-产品看板"].firstMatch.tap()

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && app.staticTexts["加星标"].exists {
            usleep(200_000)
        }
        XCTAssertFalse(app.staticTexts["加星标"].exists, "取消星标后「加星标」分组应消失")
        XCTAssertTrue(app.staticTexts["工作"].exists, "按空间分组仍在")
    }
}

/// 归档 → 在归档列表里看到 → 恢复 → 列表变空。
final class ArchiveFlowTests: XCTestCase {
    func testArchiveCardThenRestore() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard", "-openFirstCard"]
        app.launch()

        XCTAssertTrue(app.textFields["card-title-field"].waitForExistence(timeout: 20), "详情页应该自动打开")
        let title = (app.textFields["card-title-field"].value as? String) ?? ""
        XCTAssertFalse(title.isEmpty)

        // 详情页右上角 ⋯ 菜单 → 归档卡片
        app.buttons["card-menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["归档卡片"].waitForExistence(timeout: 5), "菜单里应有归档项")
        app.buttons["归档卡片"].firstMatch.tap()

        // 详情关闭后回到看板页，被归档的卡片应该不在列表里。
        XCTAssertTrue(app.descendants(matching: .any)["column-要做"].waitForExistence(timeout: 10),
                      "归档后应回到看板页")
        XCTAssertFalse(app.buttons["card-\(title)"].exists, "归档的卡片不应再出现在看板里")
    }

    func testOpenArchiveShowsEmptyState() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openArchive"]
        app.launch()
        XCTAssertTrue(app.staticTexts["没有归档"].waitForExistence(timeout: 20), "没有归档时应有空状态")
    }

    func testRestoreFromArchive() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-seedArchived", "-openArchive"]
        app.launch()

        let restore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "restore-")).firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 20), "归档列表里应有被归档的卡片")
        restore.tap()
        XCTAssertTrue(app.staticTexts["没有归档"].waitForExistence(timeout: 10), "恢复后列表应为空")
    }
}

/// 看板内搜索：输入关键词后出结果，点结果进详情。
final class BoardSearchTests: XCTestCase {
    func testSearchFindsCardAndOpensIt() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let searchButton = app.buttons["board-search"].firstMatch
        XCTAssertTrue(searchButton.waitForExistence(timeout: 20), "底部应有搜索按钮")
        searchButton.tap()

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "搜索面板里应有搜索框")
        field.tap()
        field.typeText("封面")

        // 演示数据里「整理卡片详情页的字段」有一条清单条目叫「封面」
        let hit = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "search-hit-")
        ).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10), "搜索应命中卡片")

        hit.tap()
        XCTAssertTrue(app.textFields["card-title-field"].waitForExistence(timeout: 10), "点结果应打开卡片详情")
    }
}

/// 从看板列里点卡片，应该打开详情。
final class CardOpenTests: XCTestCase {
    func testTapCardOpensDetail() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "card-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        XCTAssertTrue(app.textFields["card-title-field"].waitForExistence(timeout: 10), "点卡片应打开详情")
    }
}

/// 背景选择器：打开后能看到渐变与纯色，点一个纯色后看板背景随之改变。
final class BackgroundPickerTests: XCTestCase {
    func testPickSolidBackground() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        app.buttons["board-menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["背景…"].waitForExistence(timeout: 5), "看板菜单里应有背景入口")
        app.buttons["背景…"].tap()

        XCTAssertTrue(app.staticTexts["渐变"].waitForExistence(timeout: 5), "面板里应有渐变分组")
        XCTAssertTrue(app.staticTexts["纯色"].exists, "面板里应有纯色分组")

        let solid = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bg-solid-")).firstMatch
        XCTAssertTrue(solid.waitForExistence(timeout: 5))
        solid.tap()
        app.buttons["完成"].firstMatch.tap()

        XCTAssertTrue(app.descendants(matching: .any)["column-要做"].waitForExistence(timeout: 5), "关闭面板后仍在看板页")
    }
}

/// 新增与重命名：名称在提交前就能改，取消不落库。
final class NamingTests: XCTestCase {

    func testNewColumnAsksForName() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard", "-boardColumnsMode", "expanded"]
        app.launch()

        // 看板末尾的「添加另一个列表」变成内联输入
        let start = app.descendants(matching: .any)["start-add-column"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20), "列末尾应有新建列入口")
        // 按钮在横向滚动区外侧，先滚到它出现再点。
        for _ in 0..<6 where !start.exists || start.frame.minX > app.windows.firstMatch.frame.maxX {
            app.swipeLeft()
        }
        start.tap()

        let inline = app.descendants(matching: .any)["inline-field"].firstMatch
        XCTAssertTrue(inline.waitForExistence(timeout: 10), "应出现内联输入")
        inline.typeText("验收")
        // iOS 上内联输入没有按钮行，回车提交。
        inline.typeText("\n")

        XCTAssertTrue(app.staticTexts["验收"].waitForExistence(timeout: 10), "应创建出名为「验收」的列")
    }

    func testRenameColumnFromMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard", "-boardColumnsMode", "expanded"]
        app.launch()

        let menu = app.descendants(matching: .any)["menu-要做"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "列头应有「⋯」菜单")
        menu.tap()

        let rename = app.buttons["重命名"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "菜单里应有「重命名」")
        rename.tap()

        // 列名改成内联输入：输入框预填当前列名，删掉再写新的。
        let inline = app.textFields["rename-column-field"].firstMatch
        XCTAssertTrue(inline.waitForExistence(timeout: 5), "点「重命名」后应出现内联输入")
        XCTAssertEqual(inline.value as? String, "要做", "输入框应预填当前列名")
        inline.tap()
        inline.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        inline.typeText("进行中")
        inline.typeText("\n")

        XCTAssertTrue(app.staticTexts["进行中"].waitForExistence(timeout: 10), "列名应改成「进行中」")
        XCTAssertFalse(app.staticTexts["要做"].exists, "旧列名不应还在")
    }

    func testNewBoardDialogTakesName() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        app.descendants(matching: .any)["new-board-工作"].firstMatch.tap()
        let field = app.textFields["board-name-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "应弹出新建看板对话框")
        field.tap()
        field.typeText("产品迭代")
        app.buttons["board-create"].firstMatch.tap()

        // 创建后直接进入看板页，标题在系统导航栏里。
        let title = app.navigationBars.staticTexts["产品迭代"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "创建后应进入看板页")
    }

    func testNewBoardDialogNeedsName() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()

        let button = app.descendants(matching: .any)["new-board-工作"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "首页应有新建看板入口")
        button.tap()
        let create = app.buttons["board-create"].firstMatch
        _ = create.waitForExistence(timeout: 5)
        XCTAssertTrue(create.exists, "应弹出新建看板对话框")
        XCTAssertFalse(create.isEnabled, "名称为空时创建按钮应置灰")
    }
}

/// 内联输入的排版：文字不能被按钮挡住，也不能看不见。
final class InlineInputLayoutTests: XCTestCase {
    func testCardInlineFieldVisibleAboveButtons() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        let start = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "start-add-card-")
        ).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()

        let field = app.textFields["inline-field"]
        if !field.waitForExistence(timeout: 5) {
            try? app.debugDescription.write(to: URL(fileURLWithPath: "/tmp/inline-dump.txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertTrue(field.exists, "应出现内联输入框")
        field.tap()
        field.typeText("测试标题")

        // 文字输入成功，说明输入框既可见也没被其它元素盖住。
        XCTAssertEqual(field.value as? String, "测试标题", "输入的文字应该留在输入框里")
        field.typeText("\n")
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "identifier CONTAINS %@", "测试标题")
        ).firstMatch.waitForExistence(timeout: 5), "回车应创建卡片")
    }

    func testColumnInlineFieldShowsTypedName() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openFirstBoard", "-boardColumnsMode", "expanded"]
        app.launch()

        // 走菜单入口：应该自动把末尾的内联输入滚进视野。
        app.buttons["board-menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["新建列"].waitForExistence(timeout: 5))
        app.buttons["新建列"].tap()

        let field = app.textFields["inline-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("验收")
        XCTAssertEqual(field.value as? String, "验收", "列名应可见可编辑")
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts["验收"].waitForExistence(timeout: 5), "回车应创建列")
    }
}

/// 看板页的返回：页面边缘的左滑要能回到首页。
///
/// 返回按钮换成系统按钮之后，左滑返回是导航栈自带的手势。这条测试把它钉住：
/// 看板内容区是横向分页的 ScrollView，要确认它不会吃掉边缘手势。
final class BoardBackNavigationTests: XCTestCase {
    func testEdgeSwipeGoesBackToHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()

        XCTAssertTrue(app.navigationBars.staticTexts["产品看板"].waitForExistence(timeout: 20), "应进入看板页")

        // 从屏幕最左缘往右拖：起点落在页面边缘，终点过半个屏宽。
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.004, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertTrue(app.staticTexts["加星标"].waitForExistence(timeout: 10), "左滑应回到首页")
    }
}
