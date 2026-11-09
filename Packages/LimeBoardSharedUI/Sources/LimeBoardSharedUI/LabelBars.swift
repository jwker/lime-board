import SwiftUI

/// 卡片正面的标签色条：最多 3 条，按当前条数平分卡片宽度。
public struct LabelBars: View {
    public var colors: [String]

    public init(colors: [String]) {
        self.colors = colors
    }

    public var body: some View {
        let shown = Array(colors.prefix(Metrics.visibleLabelBars))
        GeometryReader { proxy in
            HStack(spacing: Metrics.labelBarSpacing) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, hex in
                    RoundedRectangle(cornerRadius: Metrics.labelBarCorner)
                        .fill(Color(hex: hex))
                        .frame(width: barWidth(count: shown.count, available: proxy.size.width))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Metrics.labelBarHeight)
        .accessibilityLabel(accessibilityText(count: shown.count))
    }

    private func barWidth(count: Int, available: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let spacing = Metrics.labelBarSpacing * CGFloat(max(0, count - 1))
        return max(0, (available - spacing) / CGFloat(count))
    }

    private func accessibilityText(count: Int) -> String {
        count == 0 ? "" : "\(count) 个标签"
    }
}
