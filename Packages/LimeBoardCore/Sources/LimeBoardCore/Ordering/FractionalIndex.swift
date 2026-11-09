import Foundation

/// 分数索引：用字典序字符串表示顺序，拖动时只改写被移动的那一行。
///
/// 键是 62 进制字符序列，按 ASCII 顺序比较：`0`–`9` 小于 `A`–`Z` 小于 `a`–`z`。
/// 生成的键不会以最小的 `0` 结尾，这样"在两个相邻键之间插入"总能找到位置，
/// 只在连续插入把空间用尽时才会返回 nil，由调用方做一次重排。
public nonisolated enum FractionalIndex {
    public static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    public static let base = digits.count
    private static let middle = base / 2

    public static func initialKey() -> String {
        String(digits[middle])
    }

    /// 返回一个严格位于 `lower` 与 `upper` 之间的键；`nil` 表示该边界无穷。
    /// 返回 nil 表示两者之间已没有空间，需要调用方重排整组键。
    public static func between(_ lower: String?, _ upper: String?) -> String? {
        switch (lower, upper) {
        case (nil, nil):
            return initialKey()
        case (nil, .some(let up)):
            return key(before: up)
        case (.some(let low), nil):
            return low + String(digits[middle])
        case (.some(let low), .some(let up)):
            guard low < up else { return nil }
            return key(between: low, and: up)
        }
    }

    /// 追加到末尾时使用。
    public static func after(_ key: String?) -> String {
        guard let key else { return initialKey() }
        return self.between(key, nil) ?? initialKey()
    }

    private static func key(before upper: String) -> String? {
        let up = indexes(of: upper)
        guard let j = up.firstIndex(where: { $0 > 0 }) else { return nil }
        let prefix = String(upper.prefix(j))
        let digit = up[j]
        if digit >= 2 {
            return prefix + String(digits[digit / 2])
        }
        // digit == 1：向左没有更小的数字位，退一位再接中点
        return prefix + String(digits[0]) + String(digits[middle])
    }

    private static func key(between lower: String, and upper: String) -> String? {
        let low = indexes(of: lower)
        let up = indexes(of: upper)
        var i = 0
        while i < low.count, i < up.count, low[i] == up[i] { i += 1 }

        if i == low.count {
            // lower 是 upper 的前缀
            guard i < up.count else { return nil }
            let digit = up[i]
            let prefix = String(upper.prefix(i))
            if digit >= 2 { return prefix + String(digits[digit / 2]) }
            if digit == 1 { return prefix + String(digits[0]) + String(digits[middle]) }
            return nil
        }
        guard i < up.count else { return nil }

        let lowDigit = low[i]
        let upDigit = up[i]
        if upDigit - lowDigit >= 2 {
            return String(lower.prefix(i)) + String(digits[(lowDigit + upDigit) / 2])
        }
        // 两个数字相邻，这一位放不下，把键接长
        return lower + String(digits[middle])
    }

    private static func indexes(of key: String) -> [Int] {
        key.map { character in
            digits.firstIndex(of: character) ?? 0
        }
    }

    /// 重排整组键：按顺序生成等距的新键。只在 `between` 返回 nil 时调用。
    public static func resequenced(count: Int) -> [String] {
        guard count > 0 else { return [] }
        let prefix = String(digits[middle])
        return (0..<count).map { index in
            let fill = String(repeating: String(digits[0]), count: 2)
            let unit = String(digits[max(1, (base - 1) / (count + 1))])
            return prefix + fill + String(format: "%03d", index) + unit
        }
    }
}
