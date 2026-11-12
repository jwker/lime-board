import Foundation

/// 排序键：定宽头 + 尾两段结构。
///
/// - 头：定宽 8 位的 62 进制整数，表达粗粒度位置，是主序。
/// - 尾：槽内细分，沿用分数索引的字典序逻辑。
///
/// 整串格式是 `头-尾`，分隔符 `-` 的 ASCII 码是 45，不在 62 进制字符表内。
/// 62 进制字符按 ASCII 升序排列，因此等宽头的字典序即数值序，比较时不需要解码成整数。
///
/// 头长度固定为 8 位是硬约束，不是实现细节：新旧两种格式的键必须能区分开，
/// 解析时才不会把老键误判成新键。键的格式要跨设备、跨版本稳定，因此这个类型
/// 是公开接口而不是实现细节。
///
/// 追加到末尾时头加一，键长因此恒定，不随元素个数增长。
public nonisolated struct SortKey: Comparable, Hashable, Sendable {

    /// 键的字符表：62 进制，按 ASCII 升序。
    public static let digits: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

    /// 字符表大小。
    public static let base: Int = digits.count

    /// 头的宽度，固定不变。新旧格式的区分依赖它。
    public static let headWidth: Int = 8

    /// 头与尾之间的分隔符，ASCII 码 45，不在字符表内。
    public static let separator: Character = "-"

    /// 分隔符的 ASCII 码，用于在字节层面定位。
    static let separatorByte: UInt8 = 45

    /// 尾在槽内的最小值。
    public static let tailOrigin: String = "0"

    /// 头的起始值：字符表的中位值加低位补零，上下都留出巨大空间。
    public static let headOrigin: String = String(digits[base / 2]) + String(repeating: "0", count: headWidth - 1)

    /// 全部头槽的数量：62^8。
    public static let headSpace: Int = (0..<headWidth).reduce(1) { result, _ in result * base }

    /// 头起始值对应的数值，恰好是头空间的中点。
    static let headOriginValue: Int = decodeHead(headOrigin)

    /// 键的原始字符串，模型里存的就是它。
    public let raw: String

    public init(raw: String) {
        self.raw = raw
    }

    init(head: Int, tail: String) {
        self.raw = Self.encodeHead(head) + String(Self.separator) + tail
    }

    // MARK: - 解析

    /// 是否带头。老格式的键没有头，一律排在新键之前。
    var hasHead: Bool {
        let bytes = raw.utf8
        guard bytes.count > Self.headWidth + 1 else { return false }
        return bytes[bytes.index(bytes.startIndex, offsetBy: Self.headWidth)] == Self.separatorByte
    }

    /// 头。老格式的键没有头，返回 `nil`。
    public var head: String? {
        guard hasHead else { return nil }
        return String(raw.prefix(Self.headWidth))
    }

    /// 尾。新格式取分隔符之后的部分；老格式整串就是尾。
    public var tail: String {
        guard hasHead else { return raw }
        return String(raw.dropFirst(Self.headWidth + 1))
    }

    /// 是否是老格式的键。老键没有头，一律排在新键之前。
    public var isLegacy: Bool { !hasHead }

    /// 头的数值。老格式的键没有头，返回 `nil`。
    var headValue: Int? {
        guard hasHead else { return nil }
        return Self.decodeHead(String(raw.prefix(Self.headWidth)))
    }

    // MARK: - 比较

    /// 比较规则：先比头，头相同再比尾。
    ///
    /// 老格式的键一律排在新格式之前；老格式之间按尾的字典序比，与改造前的行为一致。
    ///
    /// 比较走 UTF-8 视图，不复制字符：排序是仓储里最频繁的操作。
    public static func < (lhs: SortKey, rhs: SortKey) -> Bool {
        switch (lhs.hasHead, rhs.hasHead) {
        case (false, false):
            return lhs.raw < rhs.raw
        case (false, true):
            return true
        case (true, false):
            return false
        case (true, true):
            let lhsBytes = lhs.raw.utf8
            let rhsBytes = rhs.raw.utf8
            let lhsHead = lhsBytes.prefix(Self.headWidth)
            let rhsHead = rhsBytes.prefix(Self.headWidth)
            if !lhsHead.elementsEqual(rhsHead) {
                return lhsHead.lexicographicallyPrecedes(rhsHead)
            }
            let lhsTail = lhsBytes.dropFirst(Self.headWidth + 1)
            let rhsTail = rhsBytes.dropFirst(Self.headWidth + 1)
            return lhsTail.lexicographicallyPrecedes(rhsTail)
        }
    }

    /// 唯一的比较规则：按「排序键、id」升序。
    ///
    /// 排序键相同时用 id 兜底，保证比较是全序，结果与语言环境无关。
    public static func precedes(_ lhs: SortIdentity, _ rhs: SortIdentity) -> Bool {
        if lhs.key != rhs.key { return lhs.key < rhs.key }
        return lhs.id < rhs.id
    }

    // MARK: - 生成

    /// 生成一个严格位于 `lower` 与 `upper` 之间的键。`nil` 表示该边界无穷。
    /// 返回 `nil` 表示两者之间已没有空间，需要调用方重排整组键。
    ///
    /// 规则：
    /// - 首个键：头的中间值，尾为槽内最小值。
    /// - 追加到末尾：头加一，尾为槽内最小值。**键长因此恒定**，这是本方案的核心收益。
    /// - 插到最前：头减一，尾为槽内最小值。头的下方留了巨大空间，所以总有位置。
    /// - 中间有空槽：取中间的头，尾为槽内最小值。
    /// - 头相邻：同槽细分，尾取下界的后继。
    /// - 同槽：尾取两个尾之间的值。
    ///
    /// 「头相邻时取下界的后继」这一步依赖一个性质：下界若与上界头相邻，
    /// 则下界必是该头槽里尾最大的那个——否则两者之间还夹着别的键。
    /// 因此下界尾的后继必然大于槽内所有其他尾。
    public static func between(_ lower: SortKey?, _ upper: SortKey?) -> SortKey? {
        switch (lower, upper) {
        case (nil, nil):
            return SortKey(head: headOriginValue, tail: tailOrigin)

        case (nil, .some(let upper)):
            if let upperHead = upper.headValue {
                guard let head = decrement(upperHead) else { return nil }
                return SortKey(head: head, tail: tailOrigin)
            }
            // 上界是老键：新格式的键一律排在新键之后，只能留在老格式里。
            guard let tail = tailBefore(upper.tail) else { return nil }
            return SortKey(raw: tail)

        case (.some(let lower), nil):
            if let lowerHead = lower.headValue {
                guard let head = increment(lowerHead) else { return nil }
                return SortKey(head: head, tail: tailOrigin)
            }
            // 下界是老键：新格式的键都排在它后面，从头的起始值转入新格式。
            return SortKey(head: headOriginValue, tail: tailOrigin)

        case (.some(let lower), .some(let upper)):
            switch (lower.headValue, upper.headValue) {
            case (nil, nil):
                guard let tail = tailBetween(lower.tail, upper.tail) else { return nil }
                return SortKey(raw: tail)

            case (nil, .some(let upperHead)):
                guard let head = decrement(upperHead) else { return nil }
                return SortKey(head: head, tail: tailOrigin)

            case (.some, nil):
                // 老键一律排在新键之前，这个区间不存在。
                return nil

            case (.some(let lowerHead), .some(let upperHead)):
                if lowerHead == upperHead {
                    // 同一个头槽里，尾取两个尾之间的值。
                    guard let tail = tailBetween(lower.tail, upper.tail) else { return nil }
                    return SortKey(head: lowerHead, tail: tail)
                }
                guard lowerHead < upperHead else { return nil }
                if lowerHead + 1 < upperHead {
                    // 中间还有空槽。
                    return SortKey(head: lowerHead + 1, tail: tailOrigin)
                }
                // 头相邻：同槽细分，尾取下界的后继。
                return SortKey(head: lowerHead, tail: tailSuccessor(lower.tail))
            }
        }
    }

    /// 重排整组键：按顺序生成等距的新键。只在 `between` 返回 `nil` 时调用。
    ///
    /// 头有 62^8 个槽，重排时把头重新分配即可。头均匀分布在头的取值空间里，
    /// 两端各留出余量，重排之后仍然能在首尾插入。
    public static func resequenced(count: Int) -> [SortKey] {
        guard count > 0 else { return [] }
        let step = max(1, headSpace / (count + 1))
        let start = max(0, headOriginValue - ((count - 1) / 2) * step)
        return (0..<count).map { index in
            SortKey(head: start + index * step, tail: tailOrigin)
        }
    }

    // MARK: - 头的算术

    static func increment(_ head: Int) -> Int? {
        guard head + 1 < headSpace else { return nil }
        return head + 1
    }

    static func decrement(_ head: Int) -> Int? {
        guard head > 0 else { return nil }
        return head - 1
    }

    static func decodeHead(_ head: String) -> Int {
        var value = 0
        for character in head {
            value = value * base + (digits.firstIndex(of: character) ?? 0)
        }
        return value
    }

    static func encodeHead(_ value: Int) -> String {
        var characters = [Character](repeating: digits[0], count: headWidth)
        var remaining = value
        var index = headWidth - 1
        while index >= 0 {
            characters[index] = digits[remaining % base]
            remaining /= base
            index -= 1
        }
        return String(characters)
    }

    // MARK: - 尾的算术

    /// 尾的后继：在尾尾接一个中位数字。
    ///
    /// 它严格大于给定的尾，但不一定是其中最小的一个——这一点不影响正确性：
    /// 用在「头相邻」的情形里时，下界是该头槽里尾最大的那个，
    /// 因此任何大于它的尾都大于槽内所有其他尾。
    static func tailSuccessor(_ tail: String) -> String {
        tail + String(digits[base / 2])
    }

    /// 严格小于 `upper` 的尾。`nil` 表示已经到头。
    static func tailBefore(_ upper: String) -> String? {
        let indexes = digitIndexes(of: upper)
        guard let position = indexes.firstIndex(where: { $0 > 0 }) else { return nil }
        let prefix = String(upper.prefix(position))
        let digit = indexes[position]
        if digit >= 2 { return prefix + String(digits[digit / 2]) }
        // 这一位已经是最小数字，往左没有位置，退一位再接中点
        return prefix + String(digits[0]) + String(digits[base / 2])
    }

    /// 严格落在 `lower` 与 `upper` 之间的尾。`nil` 表示两者之间没有空间。
    static func tailBetween(_ lower: String, _ upper: String) -> String? {
        let low = digitIndexes(of: lower)
        let up = digitIndexes(of: upper)
        var index = 0
        while index < low.count, index < up.count, low[index] == up[index] { index += 1 }

        if index == low.count {
            // lower 是 upper 的前缀
            guard index < up.count else { return nil }
            let digit = up[index]
            let prefix = String(upper.prefix(index))
            if digit >= 2 { return prefix + String(digits[digit / 2]) }
            if digit == 1 { return prefix + String(digits[0]) + String(digits[base / 2]) }
            return nil
        }
        guard index < up.count else { return nil }

        let lowDigit = low[index]
        let upperDigit = up[index]
        if upperDigit - lowDigit >= 2 {
            return String(lower.prefix(index)) + String(digits[(lowDigit + upperDigit) / 2])
        }
        // 两个数字相邻，这一位放不下，把尾接长
        return lower + String(digits[base / 2])
    }

    private static func digitIndexes(of key: String) -> [Int] {
        key.map { digits.firstIndex(of: $0) ?? 0 }
    }
}

/// 排序时的对象身份：排序键与稳定标识。
///
/// 标识是 UUID，其 `Comparable` 遵循字节序，与语言环境无关，
/// 因此排序结果不随系统语言设置变化。
public nonisolated struct SortIdentity: Hashable, Sendable, Comparable {
    public let key: SortKey
    public let id: UUID

    public init(key: SortKey, id: UUID) {
        self.key = key
        self.id = id
    }

    public static func < (lhs: SortIdentity, rhs: SortIdentity) -> Bool {
        SortKey.precedes(lhs, rhs)
    }
}
