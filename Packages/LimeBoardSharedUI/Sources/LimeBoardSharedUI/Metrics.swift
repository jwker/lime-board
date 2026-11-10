import CoreGraphics
import SwiftUI

/// 间距、尺寸、圆角的统一定义。数值与需求文档一致的写在注释里。
public enum Metrics {
    /// 宽屏（iPad 与 macOS）上的固定列宽。iPhone 仍按容器宽度平分，不使用这个值。
    public static let columnWidth: CGFloat = 340
    /// 列间距。
    public static let columnSpacing: CGFloat = 12
    /// 看板页左右留边。
    public static let boardHorizontalPadding: CGFloat = 12

    public static let cardSpacing: CGFloat = 8
    public static let cardCorner: CGFloat = 10
    public static let cardPadding: CGFloat = 10
    public static let columnCorner: CGFloat = 14

    /// 标签色条：固定短条，宽 44 点、高 12 点、圆角 4 点、间距 6 点、最多 3 条。
    public static let labelBarWidth: CGFloat = 44
    public static let labelBarHeight: CGFloat = 12
    public static let labelBarCorner: CGFloat = 4
    public static let labelBarSpacing: CGFloat = 6
    public static let visibleLabelBars = 3
}
