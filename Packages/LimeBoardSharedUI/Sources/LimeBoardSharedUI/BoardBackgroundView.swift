import LimeBoardCore
import SwiftUI

/// 看板背景：纯色、渐变或图片，并负责压在看板上的文字颜色。
public struct BoardBackgroundView<Content: View>: View {
    public var background: BoardBackground
    public var backgroundImage: Image?
    @ViewBuilder public var content: Content

    public init(
        background: BoardBackground,
        backgroundImage: Image? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.background = background
        self.backgroundImage = backgroundImage
        self.content = content()
    }

    public var body: some View {
        ZStack {
            backgroundLayer
            content
        }
        .foregroundStyle(BackgroundStyle.titleColor(for: background))
    }

    /// 背景层不能参与尺寸计算：可缩放图片的固有尺寸会把 ZStack 撑大，
    /// 列与卡片会被挤出可视区域。所以统一放在按容器尺寸裁切的 GeometryReader 里。
    private var backgroundLayer: some View {
        GeometryReader { proxy in
            fill(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func fill(width: CGFloat, height: CGFloat) -> some View {
        switch background.kind {
        case .solid:
            Color(hex: background.colorHex ?? BackgroundStyle.fallbackHex)
        case .gradient:
            BackgroundCatalog.linearGradient(for: background.gradientID)
        case .image:
            if let backgroundImage {
                backgroundImage
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                Color(hex: background.colorHex ?? BackgroundStyle.fallbackHex)
            }
        }
    }
}

public enum BackgroundStyle {
    static let fallbackHex = "#3E8E68"

    /// 压在背景上的文字该用深色还是浅色。图片背景固定用浅色：
    /// 图片的明暗无法预测，可读性靠压在文字后面的局部渐变兜住
    /// （详情页导航栏那一条、首页卡片封面上半截），而不是给整屏压一层遮罩。
    public static func prefersDarkText(for background: BoardBackground) -> Bool {
        switch background.kind {
        case .image:
            return false
        case .solid:
            return ContrastColor.prefersDarkText(onHex: background.colorHex ?? fallbackHex)
        case .gradient:
            guard let preset = BackgroundCatalog.preset(id: background.gradientID ?? "") else {
                return ContrastColor.prefersDarkText(onHex: fallbackHex)
            }
            // 渐变取上下两个端点的亮度判断，够用且不引入额外计算。
            return ContrastColor.prefersDarkText(onHex: preset.top)
                && ContrastColor.prefersDarkText(onHex: preset.bottom)
        }
    }

    /// 压在看板背景上的文字颜色。
    public static func titleColor(for background: BoardBackground) -> Color {
        prefersDarkText(for: background)
            ? Color(hex: ContrastColor.darkText)
            : Color(hex: ContrastColor.lightText)
    }
}
