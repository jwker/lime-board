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

    // MARK: - 块

    /// 把一个子节点转成块。行内节点在这个层级不会出现。
    private static func blocks(from markup: Markup) -> [MarkdownBlock] {
        if let heading = markup as? Heading {
            return [.heading(level: heading.level, content: inline(from: heading))]
        }
        if let paragraph = markup as? Paragraph {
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
                // 图片没有对应的存放位置，显示替代文本。
                let alt = image.children.compactMap { ($0 as? Text)?.string }.joined()
                append(alt, to: &runs, style: style)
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
