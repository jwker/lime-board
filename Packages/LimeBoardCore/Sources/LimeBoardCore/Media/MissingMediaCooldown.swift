import Foundation

/// 取不到的图片名字与它们的冷却期。
///
/// 图确实不在本机、云端也没有的时候，界面每次重新求值都会再要一遍。滚动一下就要一轮，
/// 既没意义又费流量。这里把取不到的名字记下来，冷却期内不再请求；过了冷却期再试一次，
/// 云端后来补上了图也能自己接上。
public nonisolated struct MissingMediaCooldown {
    /// 冷却期。60 秒：比一次补图往返长得多，又不至于让用户等不到重试。
    public static let interval: TimeInterval = 60

    private var markedAt: [String: Date] = [:]

    public init() {}

    /// 这个名字还在冷却里，现在不该再请求。
    public func isCoolingDown(_ name: String, now: Date = .now) -> Bool {
        guard let marked = markedAt[name] else { return false }
        return now.timeIntervalSince(marked) < Self.interval
    }

    /// 记一次取不到。
    public mutating func markMissing(_ name: String, now: Date = .now) {
        markedAt[name] = now
    }

    /// 图补上了：这个名字不再冷却。
    public mutating func resolve(_ name: String) {
        markedAt[name] = nil
    }

    /// 全部解除。图片目录可能被外部改动过（比如云端刚补了一张）时用一个。
    public mutating func clear() {
        markedAt.removeAll()
    }
}
