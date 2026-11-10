import SwiftUI

/// 卡片正面的标签色条：最多 3 条固定宽度的短条，宽度不随卡片变化。
public struct LabelBars: View {
    public var colors: [String]

    public init(colors: [String]) {
        self.colors = colors
    }

    public var body: some View {
        let shown = Array(colors.prefix(Metrics.visibleLabelBars))
        HStack(spacing: Metrics.labelBarSpacing) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, hex in
                RoundedRectangle(cornerRadius: Metrics.labelBarCorner)
                    .fill(Color(hex: hex))
                    .frame(width: Metrics.labelBarWidth, height: Metrics.labelBarHeight)
            }
        }
        .accessibilityLabel(accessibilityText(count: shown.count))
    }

    private func accessibilityText(count: Int) -> String {
        count == 0 ? "" : "\(count) 个标签"
    }
}
