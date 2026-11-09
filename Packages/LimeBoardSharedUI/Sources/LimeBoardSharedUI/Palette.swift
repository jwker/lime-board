import SwiftUI

/// 界面用色。深色模式的取值由视觉稿最终确定，这里先给可用的系统色。
public enum Palette {
    public static let boardChrome = Color.primary
    public static let columnSurface = Color(uiColorLike: .secondarySystemGroupedBackground)
    public static let columnSurfaceDark = Color(uiColorLike: .tertiarySystemGroupedBackground)
    public static let cardSurface = Color(uiColorLike: .secondarySystemGroupedBackground)
    public static let cardSurfaceElevated = Color(uiColorLike: .systemBackground)
    public static let secondaryText = Color.secondary
    public static let completion = Color.green
    public static let overdue = Color.red
    public static let dueSoon = Color.orange
}

extension Color {
    /// 两端可用的语义色构造：iOS 用 UIColor，macOS 用 NSColor 的对应色。
    init(uiColorLike role: ColorRole) {
        #if canImport(UIKit)
        switch role {
        case .secondarySystemGroupedBackground: self = Color(uiColor: .secondarySystemGroupedBackground)
        case .tertiarySystemGroupedBackground: self = Color(uiColor: .tertiarySystemGroupedBackground)
        case .systemBackground: self = Color(uiColor: .systemBackground)
        }
        #else
        switch role {
        case .secondarySystemGroupedBackground: self = Color(nsColor: .underPageBackgroundColor)
        case .tertiarySystemGroupedBackground: self = Color(nsColor: .windowBackgroundColor)
        case .systemBackground: self = Color(nsColor: .textBackgroundColor)
        }
        #endif
    }
}

public enum ColorRole {
    case secondarySystemGroupedBackground
    case tertiarySystemGroupedBackground
    case systemBackground
}
