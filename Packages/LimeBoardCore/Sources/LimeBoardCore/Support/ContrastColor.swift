import Foundation

/// 由背景色决定前景文字用深色还是浅色。
///
/// 依据 WCAG 2.1 的相对亮度（relative luminance）：亮度高于阈值用深色文字，
/// 否则用浅色。正文对比度目标 4.5:1，大号标题可放宽到 3:1。
public nonisolated enum ContrastColor {
    public static let darkText = "#1C1C1E"
    public static let lightText = "#FFFFFF"

    public static func components(ofHex hex: String) -> (r: Double, g: Double, b: Double)? {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 3 { value = value.map { "\($0)\($0)" }.joined() }
        guard value.count == 6, let int = UInt32(value, radix: 16) else { return nil }
        return (
            Double((int >> 16) & 0xFF) / 255,
            Double((int >> 8) & 0xFF) / 255,
            Double(int & 0xFF) / 255
        )
    }

    public static func relativeLuminance(ofHex hex: String) -> Double? {
        guard let c = components(ofHex: hex) else { return nil }

        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    /// 背景上应该使用深色还是浅色文字。
    public static func prefersDarkText(onHex hex: String, threshold: Double = 0.5) -> Bool {
        guard let luminance = relativeLuminance(ofHex: hex) else { return true }
        return luminance > threshold
    }

    public static func textColor(onHex hex: String, threshold: Double = 0.5) -> String {
        prefersDarkText(onHex: hex, threshold: threshold) ? darkText : lightText
    }

    /// 两种颜色的对比度，取值 1–21。
    public static func contrastRatio(_ first: String, _ second: String) -> Double? {
        guard let a = relativeLuminance(ofHex: first),
              let b = relativeLuminance(ofHex: second) else { return nil }
        let high = max(a, b)
        let low = min(a, b)
        return (high + 0.05) / (low + 0.05)
    }
}
