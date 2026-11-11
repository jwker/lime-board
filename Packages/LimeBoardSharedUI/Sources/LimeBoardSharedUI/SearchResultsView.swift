import LimeBoardCore
import SwiftUI

/// 看板内搜索结果。片段里命中的词加粗显示。
public struct SearchResultsView: View {
    public var query: String
    public var hits: [SearchHit]
    public var onOpen: (UUID) -> Void

    public init(query: String, hits: [SearchHit], onOpen: @escaping (UUID) -> Void) {
        self.query = query
        self.hits = hits
        self.onOpen = onOpen
    }

    public var body: some View {
        Group {
            if hits.isEmpty {
                EmptyStateView(title: "没有匹配", message: "换个词试试，匹配范围是标题、描述与清单条目。")
            } else {
                List(hits) { hit in
                    // 用点击手势而不是 Button：List 行里的 plain Button 有时收不到点击。
                    VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.primary)
                            Text(hit.columnName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if !hit.snippet.isEmpty {
                                highlighted(hit.snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen(hit.cardID) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("search-hit-\(hit.title)")
                }
                .listStyle(.plain)
            }
        }
        .accessibilityIdentifier("search-results")
    }

    /// 把片段里命中的部分加粗，其余保持普通字重。
    private func highlighted(_ snippet: String) -> Text {
        guard !query.isEmpty else { return Text(snippet) }
        var result = Text("")
        var rest = Substring(snippet)
        while let range = rest.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            result = result + Text(String(rest[rest.startIndex..<range.lowerBound]))
            result = result + Text(String(rest[range])).bold()
            rest = rest[range.upperBound...]
        }
        return result + Text(String(rest))
    }
}
