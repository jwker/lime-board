import SwiftUI

/// 分页指示点。紧凑态一列一页，页码点告诉用户还有几列。
/// 没有用 TabView 自带的页码点：TabView 会把不可见页从无障碍树里移除，
/// 跨列的容器拖拽也拿不到目标列，所以分页仍用 ScrollView 自己做。
public struct PageDots: View {
    public var count: Int
    public var currentIndex: Int
    /// 点的颜色，跟随看板背景的深浅。
    public var tint: Color

    public init(count: Int, currentIndex: Int, tint: Color = .primary) {
        self.count = count
        self.currentIndex = currentIndex
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(count, 0), id: \.self) { index in
                Circle()
                    .fill(index == currentIndex ? tint : tint.opacity(0.24))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(currentIndex + 1) 列，共 \(count) 列")
        .accessibilityIdentifier("page-dots")
    }
}
