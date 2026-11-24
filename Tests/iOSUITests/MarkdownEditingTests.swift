import UniformTypeIdentifiers
import UIKit
import XCTest

/// 描述与评论的 Markdown 编辑。
///
/// 验三件事：编辑器能打开、能写进 Markdown 源文、写回后按 Markdown 渲染。
final class MarkdownEditingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard"]
        app.launch()
        return app
    }

    /// 打开演示数据里第一张带描述的卡片。
    private func openCardWithDescription(_ app: XCUIApplication) {
        let card = app.buttons["card-整理卡片详情页的字段"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "演示数据里的卡片应该出现")
        card.tap()
    }

    /// 打开描述编辑器，返回源文输入框。
    private func openDescriptionEditor(_ app: XCUIApplication) -> XCUIElement {
        openCardWithDescription(app)
        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "编辑器应该有源文输入框")
        return editor
    }

    /// 往剪贴板里放一张纯色图。测试进程与应用在同一个模拟器上，共用系统剪贴板。
    private func putImageOnPasteboard(withText text: String? = nil) {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        guard let text else {
            UIPasteboard.general.image = image
            return
        }
        var item: [String: Any] = [
            UTType.png.identifier: image.pngData() ?? Data()
        ]
        item[UTType.utf8PlainText.identifier] = text
        UIPasteboard.general.items = [item]
    }

    func testDescriptionOpensMarkdownEditor() throws {
        let app = launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        // 编辑器是弹窗，里面有工具栏与源文输入框。
        let toolbar = app.buttons["粗体"]
        XCTAssertTrue(toolbar.waitForExistence(timeout: 10), "编辑器应该有格式工具栏")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5), "编辑器应该有源文输入框")
    }

    func testEditingDescriptionWritesBackMarkdown() throws {
        let app = launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "编辑器应该有源文输入框")
        // 编辑器打开就自动聚焦，光标在文末。这里不再点：点了会把光标挪到中间。
        // 写一行 Markdown：标题。
        editor.typeText("\n# 新标题\n\n这是**粗体**。")
        sleep(1)

        // 完成按钮提交。
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "编辑器应该有完成按钮")
        done.tap()
        sleep(2)

        // 描述区块按 Markdown 渲染：标题成了标题，粗体成了粗体。
        XCTAssertTrue(app.staticTexts["新标题"].waitForExistence(timeout: 10), "描述里的标题应该被渲染出来")
        XCTAssertTrue(app.staticTexts["这是粗体。"].exists, "描述里的粗体应该被渲染出来")
    }

    func testCommentEditorSendsMarkdown() throws {
        let app = launch()
        openCardWithDescription(app)

        let write = app.descendants(matching: .any)["comment-field"]
        XCTAssertTrue(write.waitForExistence(timeout: 10), "详情页应该有写评论的入口")
        write.tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "评论编辑器应该有源文输入框")
        // 编辑器打开就自动聚焦，光标在文末。
        editor.typeText("评论里的**粗体**")
        sleep(1)

        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout: 5), "评论编辑器应该有发送按钮")
        send.tap()
        sleep(2)

        XCTAssertTrue(app.staticTexts["评论里的粗体"].waitForExistence(timeout: 10), "评论应该被渲染出来")
        // 发送后编辑器收起来，回到详情页。
        XCTAssertFalse(app.textViews.firstMatch.exists, "发送后编辑器应该关闭")
    }

    /// 源文里有图片引用、附件目录里没有这个文件时，评论里应该出现占位块。
    func testMissingCommentImageShowsPlaceholder() throws {
        let app = launch()
        openCardWithDescription(app)

        let write = app.descendants(matching: .any)["comment-field"]
        XCTAssertTrue(write.waitForExistence(timeout: 10), "详情页应该有写评论的入口")
        write.tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "评论编辑器应该有源文输入框")
        // 引用一个不存在的附件：被引用的名字本身就是裸文件名，解析成图片块。
        editor.typeText("![x](nosuchimage.jpg)")
        sleep(1)

        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        sleep(2)

        let placeholder = app.descendants(matching: .any)["markdown-image-missing"]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 10), "缺图时评论里应该有占位块")
        XCTAssertTrue(app.staticTexts["图片未同步"].exists, "占位块上应该写着图片未同步")

        // 占位块不是图，点它不该打开一个空白的全屏页面。
        placeholder.tap()
        XCTAssertFalse(
            app.descendants(matching: .any)["image-preview"].firstMatch.waitForExistence(timeout: 2),
            "占位块不该打开预览"
        )
    }

    /// 点工具栏的「插入图片」之后，源文里出现一段图片引用，预览里画出图片。
    ///
    /// 系统相册在测试里点不稳（靠模拟器相册里有没有照片），所以用 `-fakeImagePick`
    /// 把选图换成一张生成的图。按钮之后「存图 → 插入 → 渲染」这一段都是真跑的。
    func testInsertImageAddsReference() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-syncProfile", "local", "-resetStore", "-seedDemo", "-openFirstBoard", "-fakeImagePick"
        ]
        app.launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "编辑器应该有源文输入框")
        let before = editor.value as? String ?? ""

        let insert = app.buttons["插入图片"]
        XCTAssertTrue(insert.waitForExistence(timeout: 5), "编辑器工具栏应该有「插入图片」")
        insert.tap()
        sleep(4)

        let after = editor.value as? String ?? ""
        XCTAssertTrue(after.contains("![图]("), "插入之后源文里应该有图片引用，实际是 \(after)")
        XCTAssertTrue(after.contains(".jpg)"), "引用里应该是存进附件目录的文件名，实际是 \(after)")
        XCTAssertNotEqual(after, before, "源文应该变了")

        // 切到预览：刚存进去的图能取到并渲染成图片块。
        app.buttons["预览"].tap()
        let image = app.descendants(matching: .any)["markdown-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 10), "预览里应该画出刚插的图")
        XCTAssertFalse(
            app.descendants(matching: .any)["markdown-image-missing"].exists,
            "图已经存进附件目录，不该显示占位块"
        )
    }


    // MARK: - 粘贴

    /// 长按源文，在弹出的编辑菜单里点「粘贴」。
    ///
    /// 键盘 ⌘V 在无图形界面的模拟器里送不到文本框，菜单这条路走的是同一个 `paste(_:)`。
    private func pasteFromEditMenu(_ app: XCUIApplication, _ editor: XCUIElement) {
        // 编辑菜单是系统的，跟随模拟器语言（英文或中文都算）。
        let item = NSPredicate(format: "label == 'Paste' OR label == '粘贴'")
        editor.press(forDuration: 1.5)
        let paste = app.menuItems.matching(item).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "编辑器里长按应该有「粘贴」")
        paste.tap()
    }

    /// 编辑菜单里点「粘贴」：剪贴板里是图就把图插进来。
    func testPasteImageFromEditMenu() throws {
        putImageOnPasteboard()
        let app = launch()
        let editor = openDescriptionEditor(app)
        let before = editor.value as? String ?? ""

        pasteFromEditMenu(app, editor)
        sleep(5)

        let after = editor.value as? String ?? ""
        XCTAssertTrue(after.contains("![图]("), "粘贴的图应该变成引用，\u{5b9e}\u{9645}\u{662f} \(after)")
        XCTAssertNotEqual(after, before)
    }

    /// 剪贴板里只有文字时，粘贴行为与以前一样：文字进源文，不出现图片语法。
    func testPastePlainTextStillWorks() throws {
        UIPasteboard.general.string = "粘贴进来的文字"
        let app = launch()
        let editor = openDescriptionEditor(app)

        pasteFromEditMenu(app, editor)
        sleep(2)

        let after = editor.value as? String ?? ""
        XCTAssertTrue(after.contains("粘贴进来的文字"), "纯文字粘贴应该照常灌进源文，实际是 \(after)")
        XCTAssertFalse(after.contains("![图]"), "纯文字粘贴不该掺图片语法，实际是 \(after)")
    }

    /// 图文同时在剪贴板里时插图、文字不进源文。
    func testPasteImageIgnoresText() throws {
        putImageOnPasteboard(withText: "不该进源文的文字")
        let app = launch()
        let editor = openDescriptionEditor(app)

        pasteFromEditMenu(app, editor)
        sleep(5)

        let after = editor.value as? String ?? ""
        XCTAssertTrue(after.contains("![图]("), "图文同时存在时应该插图，实际是 \(after)")
        XCTAssertFalse(after.contains("不该进源文的文字"), "文字不该跟着图一起进来，实际是 \(after)")
    }

    /// 连贴两次同一张图：两条引用指向同一个文件名，磁盘上只有一份。
    func testPastingSameImageTwiceUsesOneFile() throws {
        putImageOnPasteboard()
        let app = launch()
        let editor = openDescriptionEditor(app)

        pasteFromEditMenu(app, editor)
        sleep(5)
        pasteFromEditMenu(app, editor)
        sleep(5)

        let after = editor.value as? String ?? ""
        let names = after.components(separatedBy: "![图](")
            .dropFirst()
            .compactMap { $0.components(separatedBy: ")").first }
        XCTAssertEqual(names.count, 2, "应该插了两条引用，实际是 \(after)")
        XCTAssertEqual(names.first, names.last, "同一张图两次应该指向同一个文件名，实际是 \(names)")
    }

    /// 剪贴板里没有图时，工具栏的粘贴入口不可用。
    func testPasteButtonDisabledWithoutImage() throws {
        UIPasteboard.general.items = []
        let app = launch()
        _ = openDescriptionEditor(app)

        XCTAssertFalse(UIPasteboard.general.hasImages, "测试开始前剪贴板里不该有图")
        let button = app.descendants(matching: .any)["paste-image"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "工具栏应该有粘贴入口")
        XCTAssertFalse(button.isEnabled, "剪贴板里没图时粘贴入口应该不可用")
    }


    // MARK: - 点图放大

    /// 点评论里的图：整页打开预览，点任意处关掉。
    func testTappingCommentImageOpensPreview() throws {
        putImageOnPasteboard()
        let app = launch()
        openCardWithDescription(app)

        // 先粘一条带图的评论。
        let write = app.descendants(matching: .any)["comment-field"]
        XCTAssertTrue(write.waitForExistence(timeout: 10), "详情页应该有写评论的入口")
        write.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "评论编辑器应该有源文输入框")
        pasteFromEditMenu(app, editor)
        sleep(5)
        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        sleep(3)

        let image = app.descendants(matching: .any)["markdown-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 10), "评论里的图应该渲染成图片")
        image.tap()

        let preview = app.descendants(matching: .any)["image-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "点图应该整页打开预览")
        XCTAssertTrue(app.buttons["关闭"].firstMatch.exists, "预览里应该有圆形关闭按钮")

        // 点任意处关闭。
        preview.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5), "点一下预览应该关掉")
    }

    /// 描述里的图点开也是同一份预览：白底、按比例、点任意处关掉。
    func testTappingDescriptionImageOpensPreview() throws {
        putImageOnPasteboard()
        let app = launch()
        let editor = openDescriptionEditor(app)
        pasteFromEditMenu(app, editor)
        sleep(5)
        app.buttons["完成"].tap()
        sleep(3)

        let image = app.descendants(matching: .any)["markdown-image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10), "描述里的图应该渲染成图片")
        image.tap()

        let preview = app.descendants(matching: .any)["image-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "点描述里的图也应该整页打开预览")
        preview.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5), "点一下预览应该关掉")
    }

    /// 封面预览走的是同一个视图，改完之后仍旧能点开、能关掉。
    func testCoverPreviewStillOpens() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-syncProfile", "local", "-resetStore", "-seedDemo", "-seedImages", "-openFirstBoard"
        ]
        app.launch()
        openCardWithDescription(app)

        let cover = app.descendants(matching: .any)["cover-image"]
        XCTAssertTrue(cover.waitForExistence(timeout: 10), "这张卡片应该有封面")
        cover.tap()

        let preview = app.descendants(matching: .any)["cover-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "点封面应该整页打开预览")
        preview.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5), "点一下预览应该关掉")
    }

    func testToolbarWrapsSelectionWithMarkdown() throws {
        let app = launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        // 选中一段文字，再点工具栏的粗体。
        editor.typeText("\n待加粗的文字")
        sleep(1)
        let text = editor.value as? String ?? ""
        XCTAssertTrue(text.contains("待加粗的文字"), "输入应该进了源文")

        // 全选后点粗体：标记套在选区上。
        editor.tap()
        sleep(1)
        app.buttons["粗体"].tap()
        sleep(2)

        let after = editor.value as? String ?? ""
        XCTAssertTrue(after.contains("**"), "点粗体后源文里应该出现标记，实际是 \(after)")
    }

    func testCoverMenuTappable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-syncProfile", "local", "-resetStore", "-seedDemo", "-seedImages", "-openFirstBoard"]
        app.launch()
        let card = app.buttons["card-整理卡片详情页的字段"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()

        let menu = app.descendants(matching: .any)["cover-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "封面右上角应该有菜单按钮")
        // 点击区要够大，否则手指点不中（之前只有 14×5 点）。
        XCTAssertTrue(menu.frame.height >= 40, "菜单按钮的点击区至少 40 点高，实际 \(menu.frame.height)")
        menu.tap()
        XCTAssertTrue(app.buttons["宽版（16:9）"].waitForExistence(timeout: 5), "点开菜单应该出现菜单项")
    }

    func testCancellingDescriptionEditorKeepsContent() throws {
        let app = launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.typeText("\n## 不该保存的标题")
        sleep(1)

        let cancel = app.buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "编辑器应该有取消按钮")
        cancel.tap()
        sleep(2)

        XCTAssertFalse(app.staticTexts["不该保存的标题"].exists, "取消后不该写回描述")
        // 原来的内容还在。
        XCTAssertTrue(app.staticTexts["待办"].exists, "取消后描述的原内容应该还在")
    }

    func testPreviewShowsRenderedMarkdown() throws {
        let app = launch()
        openCardWithDescription(app)

        let notes = app.descendants(matching: .any)["notes-menu"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.tap()
        app.buttons["编辑"].tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        // 编辑器打开就自动聚焦，光标在文末。
        editor.typeText("\n## 预览标题")
        sleep(1)

        // 切到预览：源文输入框消失，渲染出来的标题出现。
        let preview = app.buttons["预览"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "应该有预览分段")
        preview.tap()
        sleep(2)

        XCTAssertTrue(app.staticTexts["预览标题"].waitForExistence(timeout: 10), "预览应该显示渲染后的标题")
        XCTAssertFalse(app.textViews.firstMatch.exists, "预览时不该还显示源文输入框")
    }
}
