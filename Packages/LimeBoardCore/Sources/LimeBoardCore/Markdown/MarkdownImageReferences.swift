import Foundation

/// 改源文里图片引用的目标。
///
/// 导出把裸文件名改成 `images/` 下的相对路径，导入把旧名字换成落库后的新名字。
/// 只动图片引用括号里那一段，正文其余字符原样保留（源文是唯一真相，改写不能顺手「整理」别的）。
nonisolated enum MarkdownImageReferences {
    /// 逐个处理图片引用的目标。`transform` 返回 `nil` 表示这一处不动。
    static func rewriting(in source: String, _ transform: (String) -> String?) -> String {
        guard source.contains("!["), let pattern else { return source }
        let text = source as NSString
        let matches = pattern.matches(in: source, range: NSRange(location: 0, length: text.length))
        guard !matches.isEmpty else { return source }

        var result = ""
        var cursor = 0
        for match in matches {
            let destinationRange = match.range(at: 2)
            let destination = text.substring(with: destinationRange)
            guard let replacement = transform(destination) else { continue }
            result += text.substring(with: NSRange(location: cursor, length: destinationRange.location - cursor))
            result += replacement
            cursor = destinationRange.location + destinationRange.length
        }
        result += text.substring(from: cursor)
        return result
    }

    /// `![替代文字](目标)`：第一段是开头到左括号，第二段是目标，第三段是右括号。
    ///
    /// 目标不吞空白与右括号，`![图](a.jpg "标题")` 这种带标题的写法也能认出来。
    private static let pattern = try? NSRegularExpression(
        pattern: #"(!\[[^\]]*\]\()([^)\s]+)(\))"#
    )
}
