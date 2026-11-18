import Foundation
import Testing
@testable import LimeBoardCore

@Suite("Markdown 解析")
struct MarkdownParserTests {

    @Test("空源文解析出空结构")
    func emptySource() {
        #expect(MarkdownParser.parse("").isEmpty)
        #expect(MarkdownParser.parse("   \n  ").isEmpty)
    }

    @Test("段落拆成多块，段内换行保留成换行")
    func paragraphs() {
        let blocks = MarkdownParser.parse("第一段\n\n第二段")
        #expect(blocks.count == 2)
        guard case .paragraph(let first) = blocks[0] else {
            Issue.record("第一块应该是段落")
            return
        }
        #expect(first.plainText == "第一段")
    }

    @Test("段内单个换行渲染成换行而不是空格")
    func softBreakKeepsNewline() {
        let blocks = MarkdownParser.parse("第一行\n第二行")
        #expect(blocks.count == 1)
        guard case .paragraph(let content) = blocks[0] else {
            Issue.record("应该是段落")
            return
        }
        #expect(content.plainText == "第一行\n第二行")
    }

    @Test("标题带级别")
    func heading() {
        let blocks = MarkdownParser.parse("## 二级标题")
        guard case .heading(let level, let content) = blocks[0] else {
            Issue.record("应该是标题")
            return
        }
        #expect(level == 2)
        #expect(content.plainText == "二级标题")
    }

    @Test("行内样式带在片段上")
    func inlineStyles() {
        let blocks = MarkdownParser.parse("**粗体** 与 *斜体* 与 `代码` 与 ~~删除~~")
        guard case .paragraph(let content) = blocks[0] else {
            Issue.record("应该是段落")
            return
        }
        let runs = content.runs
        #expect(runs.contains { $0.strong && $0.text == "粗体" })
        #expect(runs.contains { $0.emphasized && $0.text == "斜体" })
        #expect(runs.contains { $0.code && $0.text == "代码" })
        #expect(runs.contains { $0.strikethrough && $0.text == "删除" })
    }

    @Test("嵌套样式叠加")
    func nestedStyles() {
        let blocks = MarkdownParser.parse("***粗斜***")
        guard case .paragraph(let content) = blocks[0] else {
            Issue.record("应该是段落")
            return
        }
        #expect(content.runs.contains { $0.strong && $0.emphasized })
    }

    @Test("链接的地址带在片段上")
    func link() {
        let blocks = MarkdownParser.parse("看 [示例](https://example.com)")
        guard case .paragraph(let content) = blocks[0] else {
            Issue.record("应该是段落")
            return
        }
        #expect(content.runs.contains { $0.link == "https://example.com" && $0.text == "示例" })
    }

    @Test("图片显示替代文本")
    func image() {
        let blocks = MarkdownParser.parse("![封面](images/a.png)")
        guard case .paragraph(let content) = blocks[0] else {
            Issue.record("应该是段落")
            return
        }
        #expect(content.plainText == "封面")
    }

    @Test("无序列表与有序列表分开")
    func lists() {
        let unordered = MarkdownParser.parse("- 甲\n- 乙")
        guard case .list(let ordered, let items) = unordered[0] else {
            Issue.record("应该是列表")
            return
        }
        #expect(ordered == false)
        #expect(items.count == 2)

        let orderedBlocks = MarkdownParser.parse("1. 甲\n2. 乙")
        guard case .list(let isOrdered, let orderedItems) = orderedBlocks[0] else {
            Issue.record("应该是列表")
            return
        }
        #expect(isOrdered == true)
        #expect(orderedItems.count == 2)
    }

    @Test("嵌套列表按层级挂在父项里")
    func nestedList() {
        let blocks = MarkdownParser.parse("- 甲\n  - 甲一\n- 乙")
        guard case .list(_, let items) = blocks[0] else {
            Issue.record("应该是列表")
            return
        }
        #expect(items.count == 2)
        #expect(items[0].blocks.contains { block in
            if case .list = block { return true }
            return false
        })
    }

    @Test("任务列表带勾选状态")
    func taskList() {
        let blocks = MarkdownParser.parse("- [ ] 未完成\n- [x] 已完成")
        guard case .list(_, let items) = blocks[0] else {
            Issue.record("应该是列表")
            return
        }
        #expect(items[0].checkbox == .unchecked)
        #expect(items[1].checkbox == .checked)
    }

    @Test("引用块里可以再放块")
    func quote() {
        let blocks = MarkdownParser.parse("> 引用内容")
        guard case .quote(let inner) = blocks[0] else {
            Issue.record("应该是引用")
            return
        }
        #expect(inner.count == 1)
    }

    @Test("代码块带语言标记")
    func codeBlock() {
        let blocks = MarkdownParser.parse("```swift\nlet x = 1\n```")
        guard case .code(let language, let code) = blocks[0] else {
            Issue.record("应该是代码块")
            return
        }
        #expect(language == "swift")
        #expect(code.contains("let x = 1"))
    }

    @Test("表格拆成表头与表体")
    func table() {
        let blocks = MarkdownParser.parse("| 名称 | 值 |\n|---|---|\n| 甲 | 1 |")
        guard case .table(let header, let rows, let alignments) = blocks[0] else {
            Issue.record("应该是表格")
            return
        }
        #expect(header.count == 2)
        #expect(header[0].plainText == "名称")
        #expect(rows.count == 1)
        #expect(rows[0][1].plainText == "1")
        #expect(alignments.count == 2)
    }

    @Test("分隔线单独成块")
    func rule() {
        let blocks = MarkdownParser.parse("---")
        #expect(blocks.count == 1)
        if case .rule = blocks[0] {} else {
            Issue.record("应该是分隔线")
        }
    }

    @Test("纯文本不含 Markdown 记号")
    func plainText() {
        let text = MarkdownParser.plainText(of: "**粗体** 与 [链接](https://example.com)")
        #expect(text == "粗体 与 链接")
    }

    @Test("未配对的记号按普通文字处理")
    func unmatchedMarkers() {
        let text = MarkdownParser.plainText(of: "价格 5 * 3 = 15")
        #expect(text == "价格 5 * 3 = 15")
    }

    @Test("反斜杠转义的记号还原成字面量")
    func escapedMarkers() {
        let text = MarkdownParser.plainText(of: "\\*不是斜体\\*")
        #expect(text == "*不是斜体*")
    }
}

@Suite("Markdown 纯文本")
struct MarkdownPlainTextTests {

    @Test("没有标记的源文原样返回")
    func plainSourceUnchanged() {
        let source = "记得买咖啡豆\n第二行"
        #expect(MarkdownParser.plainText(of: source) == source)
    }

    @Test("行首的列表与标题会被解析")
    func lineMarkersParsed() {
        #expect(MarkdownParser.plainText(of: "- 第一项") == "第一项")
        #expect(MarkdownParser.plainText(of: "1. 第一项") == "第一项")
        #expect(MarkdownParser.plainText(of: "# 标题") == "标题")
        #expect(MarkdownParser.plainText(of: "> 引用") == "引用")
    }

    @Test("正文里的句点不是列表标记")
    func dotInText() {
        let source = "版本 1.2 的说明"
        #expect(MarkdownParser.plainText(of: source) == source)
    }
}
