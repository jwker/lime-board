import Foundation

/// 把图片引用插进描述或评论的 Markdown 源文。
///
/// 插入的是一段独立的块：前后都补齐空行，图片引用因此总是独占一段。
/// 渲染只把独占一段的引用画成图片（见 ADR-0019），所以这条规则是渲染的前提，不是排版偏好。
///
/// 纯函数：给定文件名、源文与光标位置，返回新源文与新光标位置。
public nonisolated enum MarkdownImageInsert {
    /// 插入结果。
    public struct Result: Equatable, Sendable {
        /// 新源文。
        public var source: String
        /// 新光标位置：插进来的最后一段之后。
        public var cursor: String.Index
    }

    /// 图片引用的替代文字。固定写「图」。
    ///
    /// 它在两个地方露出来：不渲染成图片的语境（与文字同一段的引用），以及导出的 Markdown 文件。
    public static let alt = "图"

    /// 一张图的引用写法：`![图](文件名)`。
    public static func reference(for name: String) -> String {
        "![\(alt)](\(name))"
    }

    /// 把若干张图按顺序各插一段，段与段之间留一个空行。
    public static func insert(_ names: [String], into source: String, at cursor: String.Index) -> Result {
        var result = Result(source: source, cursor: clamped(cursor, in: source))
        for name in names where !name.isEmpty {
            result = insertOne(name, into: result.source, at: result.cursor)
        }
        return result
    }

    /// 插一张图。
    ///
    /// 引用前面要有空行，后面也要有空行，否则它跟相邻的文字落进同一段，渲染成替代文字而不是图片。
    /// 前面已经是空行（或者光标就在源文开头）、后面已经没有内容（或者本来就是空行）时不再补。
    private static func insertOne(_ name: String, into source: String, at cursor: String.Index) -> Result {
        let offset = source.distance(from: source.startIndex, to: cursor)
        let head = source[..<cursor]
        let rest = source[cursor...]

        let lead: String
        if cursor == source.startIndex || head.hasSuffix("\n\n") {
            lead = ""
        } else if head.hasSuffix("\n") {
            lead = "\n"
        } else {
            lead = "\n\n"
        }
        let tail = rest.isEmpty || rest.hasPrefix("\n") ? "\n" : "\n\n"

        let block = lead + reference(for: name) + tail
        var updated = source
        updated.insert(contentsOf: block, at: cursor)
        // 光标用新源文自己的索引算：插入会让原来的索引作废。
        return Result(
            source: updated,
            cursor: updated.index(updated.startIndex, offsetBy: offset + block.count)
        )
    }

    private static func clamped(_ cursor: String.Index, in source: String) -> String.Index {
        if cursor < source.startIndex { return source.startIndex }
        if cursor > source.endIndex { return source.endIndex }
        return cursor
    }
}
