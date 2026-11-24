import CoreGraphics
import SwiftUI

/// 间距、尺寸、圆角的统一定义。数值与需求文档一致的写在注释里。
public enum Metrics {
    /// 宽屏（iPad）上的固定列宽。
    public static let columnWidth: CGFloat = 300
    /// iPhone 展开态单列宽度占可用宽度的比例：第一列完整，第二列露出大半。
    public static let expandedColumnFraction: CGFloat = 0.62
    /// 列间距。
    public static let columnSpacing: CGFloat = 10
    /// 看板页左右留边。iPhone 比宽屏更宽，列两侧的呼吸感更明显。
    public static let boardHorizontalPadding: CGFloat = 20

    public static let cardSpacing: CGFloat = 8
    public static let cardPadding: CGFloat = 10

    /// 少量圆角：列、卡片、封面、按钮统一用它。
    public static let corner: CGFloat = 6
    /// 卡片详情页里两个区块之间的留白。留白处露出页面底色，块与块就分开了。
    public static let detailBlockGap: CGFloat = 14
    /// 区块内容的内边距。顶部要躲开右上角的「⋯」菜单（32 点按钮加 8 点留白），
    /// 内容一律从菜单下面那一行开始，文字与图片都不进菜单那条带子。
    public static let detailBlockPadding: CGFloat = 14
    public static let detailMenuBand: CGFloat = 40

    /// 标签色条：固定短条，宽 40 点、高 4 点、间距 4 点、最多 3 条。
    public static let labelBarWidth: CGFloat = 40
    public static let labelBarHeight: CGFloat = 4
    public static let labelBarCorner: CGFloat = 2
    public static let labelBarSpacing: CGFloat = 4
    public static let visibleLabelBars = 3
}
