import Testing
@testable import LimeBoardCore

@Suite("分数索引")
struct FractionalIndexTests {

    @Test("空边界返回初始键")
    func initial() {
        #expect(FractionalIndex.between(nil, nil) == FractionalIndex.initialKey())
    }

    @Test("追加到末尾的键保持递增")
    func appendOrder() {
        var key = FractionalIndex.initialKey()
        var keys = [key]
        for _ in 0..<500 {
            key = FractionalIndex.after(key)
            keys.append(key)
        }
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
    }

    @Test("在两个键之间插入始终位于中间")
    func betweenKeys() throws {
        let lower = "5"
        let upper = "6"
        let middle = try #require(FractionalIndex.between(lower, upper))
        #expect(lower < middle)
        #expect(middle < upper)
    }

    @Test("相邻数字位时把键接长")
    func adjacentDigits() throws {
        let middle = try #require(FractionalIndex.between("51", "52"))
        #expect("51" < middle)
        #expect(middle < "52")
    }

    @Test("前缀关系也能插入")
    func prefixCase() throws {
        let a = try #require(FractionalIndex.between("5", "51"))
        #expect("5" < a)
        #expect(a < "51")

        let b = try #require(FractionalIndex.between("5", "53"))
        #expect("5" < b)
        #expect(b < "53")
    }

    @Test("在最小键之前插入")
    func beforeFirst() throws {
        let key = try #require(FractionalIndex.between(nil, "1"))
        #expect(key < "1")

        let lower = try #require(FractionalIndex.between(nil, key))
        #expect(lower < key)
    }

    @Test("在同一位置连续插入时键仍严格递增")
    func repeatedInsertion() throws {
        var lower: String? = "5"
        var keys: [String] = ["5"]
        for _ in 0..<200 {
            let next = try #require(FractionalIndex.between(lower, "6"))
            #expect(next > (lower ?? ""))
            keys.append(next)
            lower = next
        }
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
    }

    @Test("退化边界返回 nil，由调用方重排")
    func degenerateBounds() {
        // upper 恰好是 lower 加一个最小的 0，两者之间放不下任何键。
        #expect(FractionalIndex.between("5", "50") == nil)
    }

    @Test("重排序生成的键有序且互不相同")
    func resequence() {
        let keys = FractionalIndex.resequenced(count: 120)
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
    }

    @Test("非法边界返回 nil")
    func invalidBounds() {
        #expect(FractionalIndex.between("6", "5") == nil)
        #expect(FractionalIndex.between("5", "5") == nil)
    }
}
