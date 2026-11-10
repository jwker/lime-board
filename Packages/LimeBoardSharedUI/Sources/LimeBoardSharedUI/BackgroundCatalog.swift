import LimeBoardCore
import SwiftUI

/// 看板背景的预设。色值属于视觉稿，这里先用一组能区分彼此的占位值。
public struct GradientPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let top: String
    public let bottom: String
}

public enum BackgroundCatalog {
    public static let gradients: [GradientPreset] = [
        GradientPreset(id: "meadow", name: "草", top: "#2E9563", bottom: "#57B66D"),
        GradientPreset(id: "frost", name: "冰", top: "#7AD3F0", bottom: "#2E8BC0"),
        GradientPreset(id: "tide", name: "潮", top: "#1B4FA0", bottom: "#0B2A5B"),
        GradientPreset(id: "gem", name: "晶", top: "#5B2A86", bottom: "#B03E8E"),
        GradientPreset(id: "rainbow", name: "虹", top: "#9B4FD1", bottom: "#E06BC0"),
        GradientPreset(id: "peach", name: "桃", top: "#F9774A", bottom: "#E9A24A"),
        GradientPreset(id: "blossom", name: "樱", top: "#F27FA0", bottom: "#F6A9B8"),
        GradientPreset(id: "globe", name: "野", top: "#2F6E5A", bottom: "#3FA08A"),
        GradientPreset(id: "alien", name: "夜", top: "#3C4A5E", bottom: "#243040"),
        GradientPreset(id: "ember", name: "烬", top: "#5B2208", bottom: "#8A3B12")
    ]

    public static let solids: [String] = [
        "#2E6DB4", "#C08A2E", "#3E8E68", "#B04A3A",
        "#7A5AA8", "#C0559A", "#4FAF63", "#2AA3C0", "#8A8F96"
    ]

    public static func preset(id: String) -> GradientPreset? {
        gradients.first { $0.id == id }
    }

    public static func gradientColors(for id: String?) -> [Color] {
        guard let preset = preset(id: id ?? "") else {
            return [Color(hex: "#3E8E68"), Color(hex: "#2F6E5A")]
        }
        return [Color(hex: preset.top), Color(hex: preset.bottom)]
    }

    public static func linearGradient(for id: String?) -> LinearGradient {
        LinearGradient(colors: gradientColors(for: id), startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    /// 解析 `#RRGGBB` 或 `#RGB`，解析失败时用中性灰，避免界面出现透明块。
    public init(hex: String) {
        guard let components = ContrastColorBridge.components(hex) else {
            self = Color(white: 0.5)
            return
        }
        self = Color(red: components.r, green: components.g, blue: components.b)
    }
}

enum ContrastColorBridge {
    static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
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
}
