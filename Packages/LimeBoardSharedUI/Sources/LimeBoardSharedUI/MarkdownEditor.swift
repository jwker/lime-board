import SwiftUI

/// Markdown 编辑器。
///
/// 上半是「写入 / 预览」分段，下面要么是源文要么是渲染结果，
/// 底部一条悬浮胶囊工具栏。工具栏上的动作包住选区：
/// 有选区就套上标记，没有选区就插入占位文字并把它选中。
///
/// 不做所见即所得：那样要维护富文本与源文的双向映射，
/// 光标位置、撤销栈、输入法行为都会因此出问题。
public struct MarkdownEditor: View {
    /// 源文。
    @Binding private var text: String
    /// 当前是否显示渲染预览。
    @State private var showsPreview = false
    /// 选区。工具栏的动作靠它知道包哪一段。
    @State private var selection: TextSelection?
    /// 输入框是否在前台。
    @FocusState private var isFocused: Bool

    public init(text: Binding<String>) {
        self._text = text
    }

    public var body: some View {
        VStack(spacing: 0) {
            segment
            if showsPreview {
                preview
            } else {
                source
            }
            toolbar
        }
    }

    // MARK: - 分段

    /// 「写入 / 预览」分段控件。灰底，选中项白底。
    private var segment: some View {
        HStack(spacing: 2) {
            segmentItem("写入", isPreview: false)
            segmentItem("预览", isPreview: true)
        }
        .padding(3)
        .background(Palette.detailWash, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func segmentItem(_ title: String, isPreview: Bool) -> some View {
        let selected = showsPreview == isPreview
        return Button {
            showsPreview = isPreview
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.detailInk : Palette.detailInk2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7).fill(Palette.detailRaised)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 编辑与预览

    private var source: some View {
        TextEditor(text: $text, selection: $selection)
            .scrollContentBackground(.hidden)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(Palette.detailInk)
            .focused($isFocused)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                // 光标落在文末：接着写就行，要重写就自己全选。
                //
                // 不设的话光标默认落在源文中间，输入会插到旧内容中间，
                // 用户想加一句却变成两段混在一起。
                //
                // 先聚焦再设选区：输入框没有焦点时会自己接管光标位置，
                // 把程序化设的选区覆盖掉。
                isFocused = true
                guard !text.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(50))
                selection = TextSelection(insertionPoint: text.endIndex)
            }
    }

    private var preview: some View {
        ScrollView {
            MarkdownView(text, baseStyle: .body)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }

    // MARK: - 工具栏

    /// 底部一条悬浮胶囊工具栏。
    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(MarkdownFormat.all) { format in
                Button {
                    apply(format)
                } label: {
                    Image(systemName: format.symbol)
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.detailInk)
                        .frame(width: 42, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(format.title)
                .accessibilityLabel(format.title)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Palette.detailWash, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    // MARK: - 应用格式

    /// 把一个格式动作套到选区上。
    ///
    /// 选区是整段源文时（刚打开编辑器的状态），动作改为在光标处插入，
    /// 不把标记套住整段：那样得到的是一段被包起来的旧内容，不是用户想要的。
    private func apply(_ format: MarkdownFormat) {
        let current = text
        let target = selectedRange(in: current)
        let selected = String(current[target])
        let wholeTextSelected = target == current.startIndex..<current.endIndex

        switch format.kind {
        case .wrap(let prefix, let suffix, let placeholder):
            if wholeTextSelected {
                insert(prefix + placeholder + suffix, selecting: placeholder)
                return
            }
            let body = selected.isEmpty ? placeholder : selected
            let replacement = prefix + body + suffix
            replace(target, with: replacement, selecting: body)
        case .linePrefix(let prefix):
            if wholeTextSelected {
                insert(prefix + MarkdownFormat.listPlaceholder, selecting: "")
                return
            }
            // 列表与引用都是行首标记，作用于选区所在的每一行。
            let lines = current[target].components(separatedBy: "\n")
            let replaced = lines
                .map { line in
                    line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : prefix + line
                }
                .joined(separator: "\n")
            replace(target, with: replaced, selecting: "")
        }
    }

    /// 选区范围。没有选区时取光标处，长度为零。
    private func selectedRange(in current: String) -> Range<String.Index> {
        guard let selection, case .selection(let range) = selection.indices else {
            let end = current.endIndex
            return end..<end
        }
        return range
    }

    /// 在光标处插入一段文字。
    private func insert(_ content: String, selecting selected: String) {
        let cursor = selectedRange(in: text).lowerBound
        var updated = text
        updated.insert(contentsOf: content, at: cursor)
        text = updated
        if !selected.isEmpty, let range = updated.range(of: selected, range: cursor..<updated.endIndex) {
            selection = TextSelection(range: range)
        } else {
            selection = TextSelection(insertionPoint: cursor)
        }
    }

    /// 替换一段文字，并可把其中的某一段设为新的选区。
    private func replace(_ range: Range<String.Index>, with replacement: String, selecting selected: String) {
        var updated = text
        updated.replaceSubrange(range, with: replacement)
        text = updated

        guard !selected.isEmpty, let start = updated.range(of: selected, range: range.lowerBound..<updated.endIndex) else {
            // 没有可选中的内容时，把光标放到替换内容的末尾。
            let end = updated.index(range.lowerBound, offsetBy: replacement.count)
            selection = TextSelection(insertionPoint: end)
            return
        }
        selection = TextSelection(range: start)
    }
}

/// 工具栏上的一个格式动作。
public struct MarkdownFormat: Identifiable, Sendable {
    /// 动作的类型。
    public enum Kind: Sendable {
        /// 包住选区，前后各加一段标记。
        case wrap(prefix: String, suffix: String, placeholder: String)
        /// 给选区所在的每一行加行首标记。
        case linePrefix(prefix: String)
    }

    public let id: String
    /// 按钮上的名字，也是无障碍标签。
    public let title: String
    /// 按钮上的图标。
    public let symbol: String
    /// 动作怎么做。
    public let kind: Kind

    private init(id: String, title: String, symbol: String, kind: Kind) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.kind = kind
    }

    /// 列表与引用的占位文字。
    public static let listPlaceholder = "文字"

    /// 工具栏上的全部动作。
    public static let all: [MarkdownFormat] = [
        MarkdownFormat(id: "bold", title: "粗体", symbol: "bold",
                       kind: .wrap(prefix: "**", suffix: "**", placeholder: "粗体")),
        MarkdownFormat(id: "italic", title: "斜体", symbol: "italic",
                       kind: .wrap(prefix: "*", suffix: "*", placeholder: "斜体")),
        MarkdownFormat(id: "code", title: "行内代码", symbol: "chevron.left.forwardslash.chevron.right",
                       kind: .wrap(prefix: "`", suffix: "`", placeholder: "代码")),
        MarkdownFormat(id: "link", title: "链接", symbol: "link",
                       kind: .wrap(prefix: "[", suffix: "](https://)", placeholder: "链接文字")),
        MarkdownFormat(id: "bullet", title: "无序列表", symbol: "list.bullet",
                       kind: .linePrefix(prefix: "- ")),
        MarkdownFormat(id: "ordered", title: "有序列表", symbol: "list.number",
                       kind: .linePrefix(prefix: "1. ")),
        MarkdownFormat(id: "quote", title: "引用", symbol: "text.quote",
                       kind: .linePrefix(prefix: "> "))
    ]
}
