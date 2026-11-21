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
            if background.kind == .image {
                // 图片背景压一层遮罩，保证对比度；具体强度等视觉稿。
                Color.black.opacity(0.28).ignoresSafeArea()
            }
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

    /// 压在背景上的文字该用深色还是浅色。图片背景因为叠了暗角，固定用浅色。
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
