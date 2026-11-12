import Foundation
import Testing
@testable import LimeBoardCore

@Suite("排序键")
struct SortKeyTests {

    // MARK: - 生成规则

    @Test("首个键落在头的中间，两端都留出空间")
    func firstKey() throws {
        let key = try #require(SortKey.between(nil, nil))
        #expect(key.isLegacy == false)
        #expect(key.head?.count == SortKey.headWidth)
        #expect(key.tail.isEmpty == false)

        let before = try #require(SortKey.between(nil, key))
        #expect(before < key)
        let after = try #require(SortKey.between(key, nil))
        #expect(key < after)
    }

    @Test("追加到末尾时键严格递增")
    func appendIncreases() throws {
        var keys = [try #require(SortKey.between(nil, nil))]
        for _ in 0..<2000 {
            let next = try #require(SortKey.between(keys[keys.count - 1], nil))
            keys.append(next)
        }
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
    }

    @Test("追加到末尾时键长恒定，不随元素个数增长")
    func appendLengthIsConstant() throws {
        var keys = [try #require(SortKey.between(nil, nil))]
        for _ in 0..<2000 {
            keys.append(try #require(SortKey.between(keys[keys.count - 1], nil)))
        }
        let lengths = Set(keys.map(\.raw.count))
        #expect(lengths.count == 1)
    }

    @Test("两千张卡的排序键总长度远小于旧格式")
    func totalLengthShrinks() throws {
        var keys = [try #require(SortKey.between(nil, nil))]
        for _ in 0..<2000 {
            keys.append(try #require(SortKey.between(keys[keys.count - 1], nil)))
        }
        let total = keys.reduce(0) { $0 + $1.raw.count }
        // 旧格式每追加一张卡就把键接长一位，总长度是元素个数的平方级。
        #expect(total < 100_000)
    }

    @Test("插到最前时键严格变小，反复插入仍然成功")
    func insertAtFront() throws {
        let first = try #require(SortKey.between(nil, nil))
        var keys = [first]
        for _ in 0..<1000 {
            let next = try #require(SortKey.between(nil, keys[0]))
            #expect(next < keys[0])
            keys.insert(next, at: 0)
        }
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
    }

    @Test("生成的键严格落在上下界之间")
    func generatedKeyIsBetweenBounds() throws {
        let first = try #require(SortKey.between(nil, nil))
        var lower = first
        var upper = try #require(SortKey.between(first, nil))
        for _ in 0..<200 {
            guard let middle = SortKey.between(lower, upper) else {
                // 区间里没有空间了，换一个更宽的区间继续。
                upper = try #require(SortKey.between(upper, nil))
                continue
            }
            #expect(lower < middle)
            #expect(middle < upper)
            lower = middle
        }
    }

    @Test("两个键之间没有空间时返回 nil，由调用方重排")
    func noSpaceReturnsNil() throws {
        let first = try #require(SortKey.between(nil, nil))
        let second = try #require(SortKey.between(first, nil))
        // 上下界颠倒，或上下界是同一个键。
        #expect(SortKey.between(second, first) == nil)
        #expect(SortKey.between(first, first) == nil)
    }

    @Test("同一个头槽里的空间用尽时返回 nil")
    func slotSpaceRunsOut() throws {
        let first = try #require(SortKey.between(nil, nil))
        let second = try #require(SortKey.between(first, nil))
        // 同一个头槽里的两个键，尾有前缀关系。
        var upper = try #require(SortKey.between(first, second))
        #expect(upper.head == first.head)

        // 下界固定、上界不断下移，槽里的空间会被一点点吃掉。
        var inserted = 0
        while let next = SortKey.between(first, upper) {
            upper = next
            inserted += 1
            if inserted > 100 { break }
        }
        #expect(inserted > 0)
        // 空间用尽之后返回 nil，调用方据此重排整组键。
        #expect(SortKey.between(first, upper) == nil)
    }

    @Test("同槽拥挤时键长增长在可接受范围内")
    func crowdingKeepsKeysShort() throws {
        var keys = [try #require(SortKey.between(nil, nil))]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<5000 {
            let at = Int.random(in: 0...keys.count, using: &generator)
            let lower = at > 0 ? keys[at - 1] : nil
            let upper = at < keys.count ? keys[at] : nil
            guard let key = SortKey.between(lower, upper) else { continue }
            keys.insert(key, at: at)
        }
        #expect(keys == keys.sorted())
        #expect(Set(keys).count == keys.count)
        // 大量键挤进同一个头槽时尾会变长，但仍远小于旧格式的平方级增长。
        let longest = keys.map(\.raw.count).max() ?? 0
        #expect(longest <= 40)
    }

    @Test("同一对相邻键之间反复嵌套插入都成功")
    func nestedInsertion() throws {
        let lower = try #require(SortKey.between(nil, nil))
        let upper = try #require(SortKey.between(lower, nil))
        var current = lower
        for _ in 0..<300 {
            let next = try #require(SortKey.between(current, upper))
            #expect(current < next)
            #expect(next < upper)
            current = next
        }
    }

    @Test("头相邻时落在下界的头里，同槽时尾取两者之间")
    func headAndSlotRules() throws {
        let lower = try #require(SortKey.between(nil, nil))
        let upper = try #require(SortKey.between(lower, nil))

        // 下界与上界的头相邻，生成的键留在下界的头里。
        let adjacent = try #require(SortKey.between(lower, upper))
        #expect(adjacent.head == lower.head)
        #expect(lower < adjacent)
        #expect(adjacent < upper)

        // 同一个头里，生成的键留在同一个头里。
        let sameSlot = try #require(SortKey.between(lower, adjacent))
        #expect(sameSlot.head == lower.head)
        #expect(lower < sameSlot)
        #expect(sameSlot < adjacent)
    }

    @Test("尾是前缀关系时也能插入")
    func tailPrefixCase() throws {
        let first = try #require(SortKey.between(nil, nil))
        let second = try #require(SortKey.between(first, nil))
        // 同一个头槽里，尾与上界的尾是前缀关系。
        let sameSlot = try #require(SortKey.between(first, second))
        #expect(sameSlot.head == first.head)

        let middle = try #require(SortKey.between(first, sameSlot))
        #expect(first < middle)
        #expect(middle < sameSlot)
    }

    @Test("上下界颠倒时返回 nil")
    func reversedBounds() throws {
        let first = try #require(SortKey.between(nil, nil))
        let second = try #require(SortKey.between(first, nil))
        #expect(SortKey.between(second, first) == nil)
    }

    @Test("中间有空槽时头落在两个头之间")
    func middleSlot() throws {
        let lower = try #require(SortKey.between(nil, nil))
        let upper = try #require(SortKey.between(nil, nil))
        let far = try #require(SortKey.between(upper, nil))
        let middle = try #require(SortKey.between(lower, far))
        #expect(lower < middle)
        #expect(middle < far)
    }

    // MARK: - 比较规则

    @Test("比较器按排序键再按标识升序")
    func comparatorUsesKeyThenID() throws {
        let lowKey = try #require(SortKey.between(nil, nil))
        let highKey = try #require(SortKey.between(lowKey, nil))
        let small = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let large = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        #expect(SortKey.precedes(SortIdentity(key: lowKey, id: large), SortIdentity(key: highKey, id: small)))
        #expect(SortKey.precedes(SortIdentity(key: lowKey, id: small), SortIdentity(key: lowKey, id: large)))
        #expect(SortKey.precedes(SortIdentity(key: lowKey, id: small), SortIdentity(key: lowKey, id: small)) == false)
    }

    @Test("键相同时按标识排序，结果与语言环境无关")
    func identicalKeysAreOrderedByID() {
        let key = SortKey(raw: "00000000-0")
        let ids = (0..<8).map { _ in UUID() }
        let identities = ids.map { SortIdentity(key: key, id: $0) }
        #expect(identities.sorted() == identities.sorted(by: { $0.id < $1.id }))
    }

    @Test("新格式的键按整串字典序与分段比较结果一致")
    func rawOrderMatchesSegmentOrder() throws {
        var keys = [try #require(SortKey.between(nil, nil))]
        for _ in 0..<100 {
            let lower = keys[keys.count - 1]
            keys.append(try #require(SortKey.between(lower, nil)))
        }
        let bySegment = keys.sorted()
        let byRaw = keys.map(\.raw).sorted().map(SortKey.init(raw:))
        #expect(bySegment == byRaw)
    }

    // MARK: - 老格式的键

    @Test("老格式的键没有头，新格式的键有定宽的头")
    func legacyDetection() throws {
        let legacy = SortKey(raw: "VVV")
        #expect(legacy.isLegacy)
        #expect(legacy.head == nil)
        #expect(legacy.tail == "VVV")

        let modern = try #require(SortKey.between(nil, nil))
        #expect(modern.isLegacy == false)
        #expect(modern.head?.count == SortKey.headWidth)
    }

    @Test("老键一律排在新键之前")
    func legacySortsFirst() throws {
        let modern = try #require(SortKey.between(nil, nil))
        let legacy = SortKey(raw: "z")
        #expect(legacy < modern)
        #expect((modern < legacy) == false)
    }

    @Test("新老格式混在一起时比较是全序、无重复")
    func mixedFormatsAreTotalOrder() throws {
        let modern = try #require(SortKey.between(nil, nil))
        let keys: [SortKey] = [
            SortKey(raw: "0"),
            SortKey(raw: "5"),
            SortKey(raw: "VV"),
            SortKey(raw: "z"),
            modern,
            try #require(SortKey.between(modern, nil))
        ]
        let sorted = keys.sorted()
        #expect(sorted.count == keys.count)
        #expect(Set(sorted).count == keys.count)
        // 老键全在前，新键全在后。
        #expect(sorted.prefix(4).allSatisfy { $0.isLegacy })
        #expect(sorted.suffix(2).allSatisfy { $0.isLegacy == false })
    }

    @Test("老键之间按尾的字典序比")
    func legacyOrderAmongThemselves() {
        let keys = [SortKey(raw: "5"), SortKey(raw: "51"), SortKey(raw: "VV")]
        #expect(keys.sorted().map(\.raw) == ["5", "51", "VV"])
    }

    // MARK: - 重排

    @Test("重排整组键后顺序正确")
    func resequenceIsOrdered() {
        for count in [1, 2, 120, 1001, 2000, 5000] {
            let keys = SortKey.resequenced(count: count)
            #expect(keys.count == count)
            #expect(keys == keys.sorted())
            #expect(Set(keys).count == count)
            // 头必须始终是定宽的，否则新旧格式的区分就不成立了。
            #expect(keys.allSatisfy { $0.head?.count == SortKey.headWidth })
        }
    }

    @Test("重排后仍然能在首尾插入")
    func resequenceKeepsRoomAtBothEnds() throws {
        let keys = SortKey.resequenced(count: 1001)
        let before = try #require(SortKey.between(nil, keys[0]))
        let after = try #require(SortKey.between(keys[keys.count - 1], nil))
        #expect(before < keys[0])
        #expect(keys[keys.count - 1] < after)
    }
}
