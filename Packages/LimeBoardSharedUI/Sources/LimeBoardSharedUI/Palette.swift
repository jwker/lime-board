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

    // MARK: - 卡片详情页
    //
    // 详情页是一套自己的语言：整页浅灰，内容区块是白的，区块之间一条细线。
    // 不用浅灰卡片堆叠 —— 那样每个区块都是一块浮起来的东西，读起来是散的。
    /// 页面底色。
    public static let detailPage = Color(light: "#F6F8FA", dark: "#0D1117")
    /// 内容区块的底色。
    public static let detailSurface = Color(light: "#FFFFFF", dark: "#161B22")
    /// 区块之间的细线。
    public static let detailLine = Color(light: "#E4E8EC", dark: "#21262D")
    /// 描边用的线：按钮与输入框的边框。
    public static let detailLineStrong = Color(light: "#D0D7DE", dark: "#30363D")
    /// 浅灰块：分段控件的轨道、工具栏的底、置灰按钮。
    public static let detailWash = Color(light: "#F0F2F4", dark: "#21262D")
    /// 浅灰块上再抬一层：分段控件的选中项。
    ///
    /// 浅色下选中项是白的（比轨道亮），深色下就得比轨道更亮，
    /// 否则选中项看着是凹进去的一块。
    public static let detailRaised = Color(light: "#FFFFFF", dark: "#30363D")
    /// 主蓝：链接、蓝色加号。
    public static let detailAccent = Color(light: "#0969DA", dark: "#4493F8")
    /// 成功绿：完成、发送。
    ///
    /// 深色下不用更亮的绿：白字压在亮绿上对比度反而不够
    /// （#2EA043 只有 3.4:1，#1F883D 有 4.5:1）。
    public static let detailGreen = Color(light: "#1F883D", dark: "#1F883D")
    /// 正文、次要、弱化三档文字。
    public static let detailInk = Color(light: "#1F2328", dark: "#E6EDF3")
    public static let detailInk2 = Color(light: "#59636E", dark: "#9198A1")
    public static let detailInk3 = Color(light: "#818B98", dark: "#6E7681")
}

#if canImport(UIKit)
/// 造一个随深浅色模式变的颜色。
///
/// `nonisolated` 是必须的：这个包默认主线程隔离，而这个闭包是
/// `UIColor` 的动态 provider，系统会在渲染线程上调用它。
/// 闭包若带着主线程隔离，渲染时就会触发线程断言。
nonisolated func dynamicUIColor(light: String, dark: String) -> UIColor {
    UIColor { traits in
        UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
    }
}
#endif

extension Color {
    /// 随深浅色模式切换的颜色。
    ///
    /// 详情页的用色是照着视觉稿取的，深色模式另有取值，
    /// 不能只给一个固定色值。
    init(light: String, dark: String) {
        #if canImport(UIKit)
        self = Color(dynamicUIColor(light: light, dark: dark))
        #else
        self = Color(hex: light)
        #endif
    }

    /// 语义色构造：iOS 用 UIColor。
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
