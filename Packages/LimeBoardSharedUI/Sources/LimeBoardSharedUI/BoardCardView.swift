import LimeBoardCore
import SwiftUI

/// 首页的看板卡片：封面、名称、卡片数、星标。
public struct BoardCardView: View {
    public var board: BoardSummary
    public var coverImage: Image?
    public var onToggleStar: () -> Void

    public init(board: BoardSummary, coverImage: Image? = nil, onToggleStar: @escaping () -> Void) {
        self.board = board
        self.coverImage = coverImage
        self.onToggleStar = onToggleStar
    }

    /// 卡片高度统一，首页的「新建看板」磁贴也用它，两者等大。
    public static let coverHeight: CGFloat = 96

    public var body: some View {
        cover
            .frame(height: Self.coverHeight)
            .frame(maxWidth: .infinity)
            // 图片背景无法预测明暗，压一层从上到下的暗角，保证名称可读。
            // 只压上半截、强度只到黑 0.10：再重就看不清封面图本身了；
            // 字是白色带投影，压得太重会盖掉照片的颜色。
            .overlay {
                if board.background.kind == .image {
                    LinearGradient(
                        colors: [.black.opacity(0.10), .black.opacity(0.02), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            // 名称压在背景区域左上角，卡片数在左下角，星标在右上角。
            .overlay(alignment: .topLeading) {
                Text(board.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(titleColor)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .padding(10)
                    .padding(.trailing, 28)
            }
            .overlay(alignment: .bottomLeading) {
                Text("\(board.cardCount) 张卡片")
                    .font(.caption2)
                    .foregroundStyle(titleColor.opacity(0.85))
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onToggleStar) {
                    Image(systemName: board.isStarred ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(board.isStarred ? Color.yellow : titleColor)
                        .shadow(radius: 1)
                        .padding(8)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("star-\(board.name)")
            }
            .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("board-\(board.name)")
    }

    /// 压在封面上的文字颜色：纯色与渐变按亮度算，图片固定用白色。
    private var titleColor: Color {
        BackgroundStyle.titleColor(for: board.background)
    }

    @ViewBuilder
    private var cover: some View {
        switch board.background.kind {
        case .solid:
            Color(hex: board.background.colorHex ?? BackgroundStyle.fallbackHex)
        case .gradient:
            BackgroundCatalog.linearGradient(for: board.background.gradientID)
        case .image:
            if let coverImage {
                GeometryReader { proxy in
                    coverImage.resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else {
                Color(hex: board.background.colorHex ?? BackgroundStyle.fallbackHex)
            }
        }
    }
}

/// 首页两组看板：加星标、按空间分组。
/// 数据准备放在这里，两个平台的首页都复用它。
public struct HomeBoardSections {
    public var starred: [BoardSummary]
    public var grouped: [(space: SpaceSummary, boards: [BoardSummary])]

    public init(spaces: [SpaceSummary], boardsBySpace: [UUID: [BoardSummary]]) {
        var all: [BoardSummary] = []
        var grouped: [(SpaceSummary, [BoardSummary])] = []
        for space in spaces {
            let boards = boardsBySpace[space.id] ?? []
            all.append(contentsOf: boards)
            grouped.append((space, boards))
        }
        starred = all.filter(\.isStarred)
        self.grouped = grouped
    }
}


/// 首页里「新建看板」的磁贴：和看板卡片等大，虚线边框表示空位。
public struct NewBoardTile: View {
    public var title: String
    public var action: () -> Void

    public init(title: String = "新建看板", action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: Metrics.corner)
                .strokeBorder(
                    Color.secondary.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
                .frame(height: BoardCardView.coverHeight)
                .overlay {
                    Label(title, systemImage: "plus")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("new-board-tile")
    }
}
