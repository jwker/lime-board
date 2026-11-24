import LimeBoardCore
import SwiftUI

/// Markdown 渲染视图。
///
/// 把核心包解析出的块结构画成界面。行内样式自己映射成字体属性，
/// 不依赖 Foundation 的意图标记在界面上的隐式处理。
public struct MarkdownView: View {
    /// 要渲染的块。
    private let blocks: [MarkdownBlock]
    /// 正文的文本样式。标题按它往上加一级。
    private let baseStyle: Font.TextStyle
    /// 图片块里的附件从这里取。没注入时画占位块。
    @Environment(\.mediaImages) private var mediaImages
    /// 点了某张图。给文件名，调用方决定怎么放大。
    private let onImageTap: ((String) -> Void)?

    public init(
        _ source: String,
        baseStyle: Font.TextStyle = .body,
        onImageTap: ((String) -> Void)? = nil
    ) {
        self.blocks = MarkdownParser.parse(source)
        self.baseStyle = baseStyle
        self.onImageTap = onImageTap
    }

    public init(
        blocks: [MarkdownBlock],
        baseStyle: Font.TextStyle = .body,
        onImageTap: ((String) -> Void)? = nil
    ) {
        self.blocks = blocks
        self.baseStyle = baseStyle
        self.onImageTap = onImageTap
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 块

    /// 渲染一个块。
    ///
    /// 返回 `AnyView`：块之间会递归嵌套（列表项里套列表、引用里套段落），
    /// `some View` 在这种自引用下推不出具体类型。
    private func blockView(_ block: MarkdownBlock) -> AnyView {
        switch block {
        case .heading(let level, let content):
            return AnyView(
                Text(attributed(content, font: headingFont(level)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            )
        case .paragraph(let content):
            return AnyView(
                Text(attributed(content, font: bodyFont))
                    .frame(maxWidth: .infinity, alignment: .leading)
            )
        case .quote(let inner):
            return AnyView(quoteView(inner))
        case .code(let language, let code):
            return AnyView(codeView(language: language, code: code))
        case .list(let ordered, let items):
            return AnyView(listView(ordered: ordered, items: items, level: 0))
        case .table(let header, let rows, let alignments):
            return AnyView(tableView(header: header, rows: rows, alignments: alignments))
        case .image(let name, let alt):
            return AnyView(imageView(name: name, alt: alt))
        case .rule:
            return AnyView(Divider().padding(.vertical, 2))
        }
    }

    private var bodyFont: Font {
        .system(baseStyle)
    }

    /// 标题字号：比正文大一级，逐级往上加，最多到 title2。
    ///
    /// 用文本样式而不是固定点数，这样跟着系统的动态字号走。
    private func headingFont(_ level: Int) -> Font {
        let styles = Font.TextStyle.orderedBySize
        guard let base = styles.firstIndex(of: baseStyle) else { return .system(baseStyle).bold() }
        let target = min(base + level, styles.count - 1)
        return .system(styles[target]).bold()
    }

    /// 引用块：左边一条竖线，内容缩进。
    private func quoteView(_ blocks: [MarkdownBlock]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle()
                .fill(Palette.detailLineStrong)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 代码块：等宽字体加底色。
    private func codeView(language: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let language, !language.isEmpty {
                Text(language)
                    .font(.caption2.monospaced())
                    .foregroundStyle(Palette.detailInk3)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            }
            Text(code)
                .font(.system(baseStyle, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .background(Palette.detailWash, in: RoundedRectangle(cornerRadius: Metrics.corner))
    }

    /// 图片块：铺满宽度、按原始比例，圆角与代码块一致。
    ///
    /// 附件还没到本机时画占位块，不画空白：评论里的图缺了会让人以为作者只写了几个字。
    private func imageView(name: String, alt: String) -> some View {
        Group {
            if let image = mediaImages?.attachmentImage(named: name) {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
                    .contentShape(Rectangle())
                    .onTapGesture { onImageTap?(name) }
                    .accessibilityLabel(alt.isEmpty ? "图片" : alt)
                    .accessibilityHint(onImageTap == nil ? "" : "点按放大预览")
                    .accessibilityIdentifier("markdown-image")
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.title3)
                    Text("图片未同步")
                        .font(.footnote)
                }
                .foregroundStyle(Palette.detailInk3)
                .frame(maxWidth: .infinity)
                .frame(height: 120)
                .background(Palette.detailWash, in: RoundedRectangle(cornerRadius: Metrics.corner))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("markdown-image-missing")
            }
        }
    }

    /// 列表。嵌套靠缩进表示。
    private func listView(ordered: Bool, items: [MarkdownListItem], level: Int) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    listRow(ordered: ordered, ordinal: index + 1, item: item, level: level)
                }
            }
        )
    }

    private func listRow(ordered: Bool, ordinal: Int, item: MarkdownListItem, level: Int) -> AnyView {
        AnyView(
            HStack(alignment: .top, spacing: 6) {
                marker(ordered: ordered, ordinal: ordinal, item: item)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(item.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .list(let childOrdered, let childItems):
                            listView(ordered: childOrdered, items: childItems, level: level + 1)
                        default:
                            blockView(block)
                        }
                    }
                }
            }
            .padding(.leading, CGFloat(level) * 16)
        )
    }

    /// 列表项前面的标记。任务列表用勾选框。
    private func marker(ordered: Bool, ordinal: Int, item: MarkdownListItem) -> AnyView {
        switch item.checkbox {
        case .some(.checked):
            return AnyView(
                Image(systemName: "checkmark.square.fill")
                    .font(.callout)
                    .foregroundStyle(Palette.completion)
            )
        case .some(.unchecked):
            return AnyView(
                Image(systemName: "square")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            )
        case nil:
            if ordered {
                return AnyView(
                    Text("\(ordinal).")
                        .font(bodyFont)
                        .monospacedDigit()
                )
            }
            return AnyView(Text("•").font(bodyFont))
        }
    }

    /// 表格。等宽列宽，表头加粗。
    private func tableView(
        header: [MarkdownInline],
        rows: [[MarkdownInline]],
        alignments: [MarkdownColumnAlignment]
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            tableRow(header, alignments: alignments, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                tableRow(row, alignments: alignments, isHeader: false)
            }
        }
        .background(Palette.detailWash, in: RoundedRectangle(cornerRadius: Metrics.corner))
    }

    private func tableRow(
        _ cells: [MarkdownInline],
        alignments: [MarkdownColumnAlignment],
        isHeader: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(attributed(cell, font: isHeader ? bodyFont.bold() : bodyFont))
                    .frame(maxWidth: .infinity, alignment: alignment(at: index, alignments: alignments))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
        }
    }

    private func alignment(at index: Int, alignments: [MarkdownColumnAlignment]) -> Alignment {
        guard alignments.indices.contains(index) else { return .leading }
        switch alignments[index] {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    // MARK: - 行内

    /// 把行内片段拼成一个带样式的文本。
    ///
    /// 样式自己映射：粗体、斜体、删除线、行内代码、链接。
    /// 不依赖 Foundation 意图标记在界面上的隐式处理，行为可控。
    private func attributed(_ content: MarkdownInline, font: Font) -> AttributedString {
        var result = AttributedString()
        for run in content.runs {
            var piece = AttributedString(run.text)
            var pieceFont = run.code ? font.monospaced() : font
            if run.strong { pieceFont = pieceFont.bold() }
            if run.emphasized { pieceFont = pieceFont.italic() }
            piece.font = pieceFont
            if run.strikethrough {
                piece.strikethroughStyle = Text.LineStyle(pattern: .solid, color: .primary)
            }
            if let link = run.link, let url = URL(string: link) {
                piece.link = url
                piece.foregroundColor = Palette.detailAccent
                piece.underlineStyle = Text.LineStyle(pattern: .solid, color: nil)
            }
            result += piece
        }
        return result
    }
}

extension Font.TextStyle {
    /// 按字号从小到大排的文本样式。标题靠在这个序列上往上取。
    static let orderedBySize: [Font.TextStyle] = [
        .caption2, .caption, .footnote, .callout, .subheadline,
        .body, .headline, .title3, .title2, .title
    ]
}
