import Foundation

/// Markdown 渲染后的块结构。
///
/// 描述与评论存的是 Markdown 源文，界面按这里定义的形状渲染。
/// 解析放在核心包，渲染放在共享界面包，两边靠这份结构对接。
public nonisolated enum MarkdownBlock: Sendable, Equatable {
    /// 标题。级别从 1 到 6。
    case heading(level: Int, content: MarkdownInline)
    /// 段落。
    case paragraph(MarkdownInline)
    /// 引用块，里面可以再嵌套块。
    case quote([MarkdownBlock])
    /// 代码块。语言标记可能没有。
    case code(language: String?, code: String)
    /// 列表。`ordered` 为真是有序列表。
    case list(ordered: Bool, items: [MarkdownListItem])
    /// 表格。表头固定一行。
    case table(header: [MarkdownInline], rows: [[MarkdownInline]], alignments: [MarkdownColumnAlignment])
    /// 图片。`name` 是附件目录里的文件名，`alt` 是源文里写的替代文字。
    ///
    /// 只有独占一段的图片引用变成这一块；与文字同一段的图片按替代文字处理。
    case image(name: String, alt: String)
    /// 分隔线。
    case rule
}

/// 列表里的一项。
public nonisolated struct MarkdownListItem: Sendable, Equatable {
    /// 任务列表的勾选状态。`nil` 表示不是任务列表项。
    public var checkbox: MarkdownCheckbox?
    /// 这一项里的内容。普通列表项通常只有一个段落。
    public var blocks: [MarkdownBlock]

    public init(checkbox: MarkdownCheckbox? = nil, blocks: [MarkdownBlock]) {
        self.checkbox = checkbox
        self.blocks = blocks
    }
}

/// 任务列表的勾选状态。
public nonisolated enum MarkdownCheckbox: Sendable, Equatable {
    case checked
    case unchecked
}

/// 表格列的对齐方式。
public nonisolated enum MarkdownColumnAlignment: Sendable, Equatable {
    case left
    case center
    case right
}

/// 段落里的行内内容。
///
/// 行内内容是一串带样式的片段。样式可以叠加：`***文字***` 同时是粗体与斜体。
public nonisolated struct MarkdownInline: Sendable, Equatable {
    /// 片段列表。
    public var runs: [MarkdownRun]

    public init(runs: [MarkdownRun]) {
        self.runs = runs
    }

    /// 去掉样式后的纯文本。搜索匹配与片段截取用它。
    public var plainText: String {
        runs.map(\.text).joined()
    }
}

/// 行内内容的一个片段。
public nonisolated struct MarkdownRun: Sendable, Equatable {
    /// 片段的文字。
    public var text: String
    /// 斜体。
    public var emphasized: Bool
    /// 粗体。
    public var strong: Bool
    /// 行内代码。
    public var code: Bool
    /// 删除线。
    public var strikethrough: Bool
    /// 链接地址。没有链接时为 `nil`。
    public var link: String?

    public init(
        text: String,
        emphasized: Bool = false,
        strong: Bool = false,
        code: Bool = false,
        strikethrough: Bool = false,
        link: String? = nil
    ) {
        self.text = text
        self.emphasized = emphasized
        self.strong = strong
        self.code = code
        self.strikethrough = strikethrough
        self.link = link
    }
}
