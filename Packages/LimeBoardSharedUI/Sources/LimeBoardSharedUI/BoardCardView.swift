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

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                cover
                    .frame(height: 88)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
                Button(action: onToggleStar) {
                    Image(systemName: board.isStarred ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(board.isStarred ? Color.yellow : Color.white)
                        .shadow(radius: 1)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("star-\(board.name)")
            }
            Text(board.name)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text("\(board.cardCount) 张卡片")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board-\(board.name)")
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

/// 首页三组看板：加星标、最近查看、按空间分组。
/// 数据准备放在这里，两个平台的首页都复用它。
public struct HomeBoardSections {
    public var starred: [BoardSummary]
    public var recent: [BoardSummary]
    public var grouped: [(space: SpaceSummary, boards: [BoardSummary])]

    public static let recentLimit = 6

    public init(spaces: [SpaceSummary], boardsBySpace: [UUID: [BoardSummary]]) {
        var all: [BoardSummary] = []
        var grouped: [(SpaceSummary, [BoardSummary])] = []
        for space in spaces {
            let boards = boardsBySpace[space.id] ?? []
            all.append(contentsOf: boards)
            grouped.append((space, boards))
        }
        starred = all.filter(\.isStarred)
        recent = all
            .filter { $0.lastOpenedAt != nil }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            .prefix(Self.recentLimit)
            .map { $0 }
        self.grouped = grouped
    }
}
