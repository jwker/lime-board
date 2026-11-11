import SwiftUI

/// 界面用色。深色模式的取值由视觉稿最终确定，这里先给可用的系统色。
public enum Palette {
    public static let boardChrome = Color.primary
    /// 列是不透明的浅灰，卡片是实色白：靠明度差区分，不做透明叠加。
    /// 用 groupedBackground 而不是 secondarySystemGroupedBackground —— 后者在 iOS 上就是白色，会和卡片撞色。
    public static let columnSurface = Color(uiColorLike: .groupedBackground)
    public static let columnSurfaceDark = Color(uiColorLike: .tertiarySystemGroupedBackground)
    public static let cardSurface = Color(uiColorLike: .secondarySystemGroupedBackground)
    public static let cardSurfaceElevated = Color(uiColorLike: .systemBackground)
    public static let secondaryText = Color.secondary
    public static let completion = Color.green
    public static let overdue = Color.red
    public static let dueSoon = Color.orange
    /// 完成日期胶囊的底色。上面压白字，需要比点缀绿更深的绿。
    public static let dueCompleteFill = Color(hex: "#1F845A")
    /// 逾期日期胶囊的底色。
    public static let dueOverdueFill = Color(hex: "#AE2E24")
    /// 「添加另一个列表」按钮的半透明底，压在看板背景上。
    public static let addColumnSurface = Color.white.opacity(0.24)
}

extension Color {
    /// 两端可用的语义色构造：iOS 用 UIColor，macOS 用 NSColor 的对应色。
    init(uiColorLike role: ColorRole) {
        #if canImport(UIKit)
        switch role {
        case .secondarySystemGroupedBackground: self = Color(uiColor: .secondarySystemGroupedBackground)
        case .tertiarySystemGroupedBackground: self = Color(uiColor: .tertiarySystemGroupedBackground)
        case .systemBackground: self = Color(uiColor: .systemBackground)
        case .groupedBackground: self = Color(uiColor: .systemGroupedBackground)
        }
        #else
        switch role {
        case .secondarySystemGroupedBackground: self = Color(nsColor: .underPageBackgroundColor)
        case .tertiarySystemGroupedBackground: self = Color(nsColor: .windowBackgroundColor)
        case .systemBackground: self = Color(nsColor: .textBackgroundColor)
        case .groupedBackground: self = Color(nsColor: .underPageBackgroundColor)
        }
        #endif
    }
}

public enum ColorRole {
    case secondarySystemGroupedBackground
    case tertiarySystemGroupedBackground
    case systemBackground
    /// 页面的分组底色：比卡片（白）暗一档，用来衬托卡片。
    case groupedBackground
}
