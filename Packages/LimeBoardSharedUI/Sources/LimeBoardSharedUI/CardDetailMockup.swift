import LimeBoardCore
import SwiftUI

/// 临时的设计稿：卡片详情页的新骨架。看完就删。
///
/// 骨架：卡片的正面在上（封面、标签色条、标题、元信息），下面是分区卡片，
/// 整页压在看板背景上。macOS 与 iOS 同一套，只是外框不同。
public struct CardDetailMockup: View {
    public enum Platform {
        case mac
        case phone
    }

    public let platform: Platform

    public init(platform: Platform) {
        self.platform = platform
    }

    public var body: some View {
        Group {
            switch platform {
            case .mac: macLayout
            case .phone: phoneLayout
            }
        }
        .frame(width: platform == .mac ? 860 : 402, height: platform == .mac ? 720 : 780)
        .background(Palette.columnSurface)
    }

    // MARK: - 外框

    private var macLayout: some View {
        VStack(spacing: 0) {
            SheetTopBar(title: "产品看板") {
                SheetCircleButton(systemImage: "ellipsis", title: "更多") {}
                SheetCircleButton(systemImage: "xmark", title: "关闭") {}
            }
            Divider()
            page
        }
    }

    private var phoneLayout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                Text("产品看板")
                    .font(.headline)
                Spacer()
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            page
        }
    }

    /// 页面底板：两端都用系统的窗口底色，不跟看板背景走。
    private var pageBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(.systemBackground)
        #endif
    }

    // MARK: - 页面本体

    private var page: some View {
        pageBackground
            .overlay {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    cardFace
                    section("位置") {
                        field("看板", "产品看板")
                        field("列", "要做")
                        field("移动", "选择目标列")
                    }
                    section("标签") {
                        HStack(spacing: 8) {
                            chip("紧急", selected: true)
                            chip("设计", selected: true)
                            chip("调研", selected: false)
                            Spacer(minLength: 0)
                        }
                    }
                    section("清单") {
                        HStack {
                            Text("拆分").font(.callout.weight(.medium))
                            Spacer()
                            Text("1/2").font(.callout).foregroundStyle(.secondary)
                        }
                        Divider().opacity(0.4)
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.square.fill")
                            Text("封面")
                            Spacer()
                        }
                        .font(.callout)
                    }
                    section("到期日与描述") {
                        field("到期日", "2026/11/23")
                        Divider().opacity(0.4)
                        Text("把最近查看的分区补上，别让首页空着一块。")
                            .font(.callout)
                    }
                    Spacer(minLength: 40)
                }
                .padding(20)
            }
            }
    }

    // MARK: - 元素

    /// 卡片正面：跟列里看到的一样，只是标题可编辑。
    private var cardFace: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.36, green: 0.62, blue: 0.48), Color(red: 0.52, green: 0.76, blue: 0.56)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "photo")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(height: platform == .mac ? 240 : 170)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 3) {
                    ForEach([Color.purple, Color.teal, Color.brown], id: \.self) { color in
                        Capsule().fill(color).frame(width: 26, height: 4)
                    }
                }
                Text("把「最近查看」的分区补上")
                    .font(.title3.weight(.semibold))
                HStack(spacing: 10) {
                    Label("11/23", systemImage: "clock")
                    Label("1/2", systemImage: "checklist")
                    Label("3", systemImage: "bubble.left")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(Metrics.cardPadding)
        }
        .background(Palette.cardSurfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .foregroundStyle(Color.primary)
    }

    /// 一个分区：标题在上，卡片在下。
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Metrics.corner))
            .foregroundStyle(Color.primary)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chip(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? Color.teal.opacity(0.9) : Color.primary.opacity(0.08))
            )
            .foregroundStyle(selected ? .white : .primary)
    }
}
