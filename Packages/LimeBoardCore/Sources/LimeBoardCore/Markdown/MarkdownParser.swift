import Foundation
import Markdown

/// 把 Markdown 源文解析成块结构。
///
/// 解析在 `swift-markdown` 之上完成，它实现 CommonMark 并带上 GFM 扩展
/// （表格、删除线、任务列表）。核心包不引入界面框架，所以这里只出结构，
/// 渲染由共享界面包负责。
public nonisolated enum MarkdownParser {

    /// 解析一段 Markdown。源文为空时返回空数组。
    public static func parse(_ source: String) -> [MarkdownBlock] {
        guard !source.isEmpty else { return [] }
        let document = Document(parsing: source, options: [.disableSmartOpts])
        var result: [MarkdownBlock] = []
        for child in document.children {
            result.append(contentsOf: blocks(from: child))
        }
        return result
    }

    /// 取渲染后的纯文本。搜索匹配与片段截取用它，避免 Markdown 记号进结果。
    ///
    /// 搜索每敲一个字都要重算一遍，一块看板两千张卡片，就是两千次调用。
    /// 所以先做一次便宜的判断：源文里没有可能被当成标记的字符时，
    /// 它本身就是纯文本，不用解析。
    public static func plainText(of source: String) -> String {
        guard needsParsing(source) else { return source }
        return parse(source)
            .map(plainText(of:))
            .joined(separator: "\n")
    }

    /// 源文里有没有可能被当成 Markdown 标记的字符。
    ///
    /// 判断偏保守：宁可多解析一次，也不要漏掉一个标记。
    private static func needsParsing(_ source: String) -> Bool {
        if source.contains(where: { "*_`[]#>~|<!&".contains($0) }) { return true }
        // 行首的列表标记、引用与标题也要看。
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("- ") || line.hasPrefix("+ ") || line.hasPrefix("> ") { return true }
            if line.hasPrefix("#") { return true }
            if let dot = line.firstIndex(of: "."), dot != line.startIndex {
                let head = line[..<dot]
                if !head.isEmpty, head.allSatisfy(\.isNumber) { return true }
            }
        }
        return false
    }

    // MARK: - 附件

    /// 图片引用的目标是不是本机附件：是就返回文件名，不是返回 `nil`。
    ///
    /// 源文里只写裸文件名（见 ADR-0019）：带目录的路径是导出文件里的写法，
    /// 带协议的地址是外部图片。两者都不在本机附件目录里。
    public static func attachmentName(from destination: String) -> String? {
        let name = destination.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard !name.contains(where: { "/:#? ".contains($0) }) else { return nil }
        return name
    }

    /// 源文里引用的附件文件名，按出现顺序。不认识的写法（外部地址、带目录的路径）不出现。
    ///
    /// 先看源文里有没有图片引用的起始标记，没有就直接返回：启动扫描要对每条评论、
    /// 每张卡片的描述各调一次，逐条解析的代价付不起。
    ///
    /// 同一张图引用两次会返回两次，去重交给调用方：「被引用的图片」那一层按名字去重。
    public static func attachmentNames(in source: String) -> [String] {
        guard source.contains("![") else { return [] }
        var walker = AttachmentWalker()
        walker.visit(Document(parsing: source, options: [.disableSmartOpts]))
        return walker.names
    }

    /// 找出源文里所有图片节点的附件名。
    private struct AttachmentWalker: MarkupWalker {
        var names: [String] = []

        mutating func visitImage(_ image: Image) {
            if let name = attachmentName(from: image.source ?? "") {
                names.append(name)
            }
            descendInto(image)
        }
    }

    // MARK: - 块

    /// 把一个子节点转成块。行内节点在这个层级不会出现。
    private static func blocks(from markup: Markup) -> [MarkdownBlock] {
        if let heading = markup as? Heading {
            return [.heading(level: heading.level, content: inline(from: heading))]
        }
        if let paragraph = markup as? Paragraph {
            // 独占一段的图片引用是一块图片；段落里还有别的内联节点时走行内那条路。
            if let image = soleImage(in: paragraph), let name = attachmentName(from: image.source ?? "") {
                return [.image(name: name, alt: altText(of: image))]
            }
            return [.paragraph(inline(from: paragraph))]
        }
        if let quote = markup as? BlockQuote {
            return [.quote(childBlocks(from: quote))]
        }
        if let code = markup as? CodeBlock {
            return [.code(language: code.language, code: code.code)]
        }
        if let list = markup as? UnorderedList {
            return [.list(ordered: false, items: listItems(from: list))]
        }
        if let list = markup as? OrderedList {
            return [.list(ordered: true, items: listItems(from: list))]
        }
        if let table = markup as? Table {
            return [.table(
                header: table.head.children.map { inline(from: $0) },
                rows: table.body.children.map { row in row.children.map { inline(from: $0) } },
                alignments: table.columnAlignments.map { alignment in
                    switch alignment {
                    case .some(.center): return .center
                    case .some(.right): return .right
                    default: return .left
                    }
                }
            )]
        }
        if markup is ThematicBreak {
            return [.rule]
        }
        return []
    }

    /// 段落里只有一张图片时返回它，否则返回 `nil`。
    ///
    /// 空白文字节点不算内容：`![图](a.jpg)` 前后多打的空格不该让它从图片块掉回段落。
    private static func soleImage(in paragraph: Paragraph) -> Image? {
        let meaningful = paragraph.children.filter { child in
            guard let text = child as? Text else { return true }
            return !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard meaningful.count == 1, let image = meaningful.first as? Image else { return nil }
        return image
    }

    /// 图片的替代文字。图片节点里的文字节点拼起来就是它。
    private static func altText(of image: Image) -> String {
        image.children.compactMap { ($0 as? Text)?.string }.joined()
    }

    /// 容器里的子块。列表项、引用块这类容器用它取自己的内容。
    private static func childBlocks(from container: some Markup) -> [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        for child in container.children {
            result.append(contentsOf: blocks(from: child))
        }
        return result
    }

    private static func listItems(from container: some Markup) -> [MarkdownListItem] {
        container.children.compactMap { child in
            guard let item = child as? ListItem else { return nil }
            let checkbox: MarkdownCheckbox? = switch item.checkbox {
            case .some(.checked): .checked
            case .some(.unchecked): .unchecked
            case nil: nil
            }
            return MarkdownListItem(checkbox: checkbox, blocks: childBlocks(from: item))
        }
    }

    // MARK: - 行内

    /// 把一个行内容器转成片段列表。
    ///
    /// 样式从外往里叠：`**粗体里的 *斜体* **` 里的斜体片段同时带粗体与斜体。
    private static func inline(from container: some Markup) -> MarkdownInline {
        var runs: [MarkdownRun] = []
        collectInline(from: container, into: &runs, style: Style())
        return MarkdownInline(runs: runs)
    }

    /// 收集过程中累积的样式。
    private struct Style {
        var emphasized = false
        var strong = false
        var code = false
        var strikethrough = false
        var link: String?
    }

    private static func collectInline(from container: some Markup, into runs: inout [MarkdownRun], style: Style) {
        for child in container.children {
            if let text = child as? Text {
                append(text.string, to: &runs, style: style)
            } else if let strong = child as? Strong {
                var next = style
                next.strong = true
                collectInline(from: strong, into: &runs, style: next)
            } else if let emphasis = child as? Emphasis {
                var next = style
                next.emphasized = true
                collectInline(from: emphasis, into: &runs, style: next)
            } else if let code = child as? InlineCode {
                var next = style
                next.code = true
                append(code.code, to: &runs, style: next)
            } else if let strike = child as? Strikethrough {
                var next = style
                next.strikethrough = true
                collectInline(from: strike, into: &runs, style: next)
            } else if let link = child as? Link {
                var next = style
                next.link = link.destination
                collectInline(from: link, into: &runs, style: next)
            } else if child is SoftBreak || child is LineBreak {
                // 段内单个换行渲染成换行，不是空格。见 ADR-0014。
                append("\n", to: &runs, style: style)
            } else if let image = child as? Image {
                // 图片没有对应的存放位置，显示替代文字。
                append(altText(of: image), to: &runs, style: style)
            } else if let html = child as? InlineHTML {
                append(html.rawHTML, to: &runs, style: style)
            } else {
                // 认识不了的内联节点按普通文字处理，不丢内容。
                collectInline(from: child, into: &runs, style: style)
            }
        }
    }

    private static func append(_ text: String, to runs: inout [MarkdownRun], style: Style) {
        guard !text.isEmpty else { return }
        runs.append(MarkdownRun(
            text: text,
            emphasized: style.emphasized,
            strong: style.strong,
            code: style.code,
            strikethrough: style.strikethrough,
            link: style.link
        ))
    }

    // MARK: - 纯文本

    private static func plainText(of block: MarkdownBlock) -> String {
        switch block {
        case .heading(_, let content), .paragraph(let content):
            return content.plainText
        case .quote(let blocks):
            return blocks.map(plainText(of:)).joined(separator: "\n")
        case .code(_, let code):
            return code
        case .image:
            // 图片块在纯文本里没有对应文字：图里的内容取不到。
            return ""
        case .list(_, let items):
            return items.map { item in
                item.blocks.map(plainText(of:)).joined(separator: "\n")
            }.joined(separator: "\n")
        case .table(let header, let rows, _):
            let all = [header] + rows
            return all.map { $0.map(\.plainText).joined(separator: "\t") }.joined(separator: "\n")
        case .rule:
            return ""
        }
    }
}
