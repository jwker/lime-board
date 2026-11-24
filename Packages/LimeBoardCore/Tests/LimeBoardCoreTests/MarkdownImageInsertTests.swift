import Foundation
import Testing
@testable import LimeBoardCore

@Suite("图片插入")
struct MarkdownImageInsertTests {

    /// 按字符偏移指定光标，测试里读起来比构造 `String.Index` 直接。
    private func insert(_ names: [String], into source: String, at offset: Int) -> MarkdownImageInsert.Result {
        MarkdownImageInsert.insert(names, into: source, at: source.index(source.startIndex, offsetBy: offset))
    }

    /// 光标距离源文开头的字符数。
    private func offset(of cursor: String.Index, in result: MarkdownImageInsert.Result) -> Int {
        result.source.distance(from: result.source.startIndex, to: cursor)
    }

    @Test("空源文插一段引用")
    func emptySource() {
        let result = insert(["a.jpg"], into: "", at: 0)
        #expect(result.source == "![图](a.jpg)\n")
        #expect(result.cursor == result.source.endIndex)
    }

    @Test("光标在行首时引用独占一段，原内容隔一个空行跟在后面")
    func atLineStart() {
        let result = insert(["a.jpg"], into: "第二行", at: 0)
        #expect(result.source == "![图](a.jpg)\n\n第二行")
        // 光标落在插入的段落之后，也就是「第二行」的开头。
        #expect(offset(of: result.cursor, in: result) == 13)
    }

    @Test("光标在行中时前后各断开一段")
    func midLine() {
        let result = insert(["a.jpg"], into: "前面后面", at: 2)
        #expect(result.source == "前面\n\n![图](a.jpg)\n\n后面")
        #expect(offset(of: result.cursor, in: result) == 17)
    }

    @Test("光标在行尾时先断段再插")
    func atLineEnd() {
        let result = insert(["a.jpg"], into: "前面", at: 2)
        #expect(result.source == "前面\n\n![图](a.jpg)\n")
        #expect(result.cursor == result.source.endIndex)
    }

    @Test("光标在下一行的行首时也先断段")
    func atNextLineStart() {
        let result = insert(["a.jpg"], into: "前面\n后面", at: 3)
        #expect(result.source == "前面\n\n![图](a.jpg)\n\n后面")
    }

    @Test("源文以换行结尾时插在下一段，中间留空行")
    func sourceEndsWithNewline() {
        let result = insert(["a.jpg"], into: "前面\n", at: 3)
        #expect(result.source == "前面\n\n![图](a.jpg)\n")
    }

    @Test("前面已经有空行时不再多补一个")
    func alreadySeparated() {
        let result = insert(["a.jpg"], into: "前面\n\n", at: 4)
        #expect(result.source == "前面\n\n![图](a.jpg)\n")
    }

    @Test("连续插两张时段与段之间留一个空行")
    func twice() {
        let first = insert(["a.jpg"], into: "", at: 0)
        let second = MarkdownImageInsert.insert(["b.jpg"], into: first.source, at: first.cursor)
        #expect(second.source == "![图](a.jpg)\n\n![图](b.jpg)\n")
        #expect(second.cursor == second.source.endIndex)
    }

    @Test("一次插多张按顺序各占一段")
    func several() {
        let result = insert(["a.jpg", "b.jpg"], into: "前面", at: 2)
        #expect(result.source == "前面\n\n![图](a.jpg)\n\n![图](b.jpg)\n")
        #expect(result.cursor == result.source.endIndex)
    }

    @Test("插进去的引用能解析成图片块")
    func parsesAsImageBlock() {
        let result = insert(["a1b2c3d4.jpg"], into: "前面", at: 2)
        #expect(MarkdownParser.parse(result.source).contains(.image(name: "a1b2c3d4.jpg", alt: "图")))
    }

    @Test("插在段落中间的那一段也能解析成图片块")
    func parsesBetweenParagraphs() {
        let result = insert(["a1b2c3d4.jpg"], into: "前面\n后面", at: 3)
        let blocks = MarkdownParser.parse(result.source)
        #expect(blocks.count == 3)
        #expect(blocks[1] == .image(name: "a1b2c3d4.jpg", alt: "图"))
    }

    @Test("没有图片时源文与光标都不动")
    func noNames() {
        let result = insert([], into: "前面", at: 2)
        #expect(result.source == "前面")
        #expect(offset(of: result.cursor, in: result) == 2)
    }
}
