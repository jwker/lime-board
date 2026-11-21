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
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // 还没输入时给提示，而不是直接说「没有匹配」。
                EmptyStateView(
                    title: "搜索卡片",
                    message: "输入关键词，匹配范围是标题、描述与清单条目。",
                    systemImage: "magnifyingglass"
                )
            } else if hits.isEmpty {
                // 系统的搜索空状态：文案与图标随系统语言走，不需要自己拼。
                ContentUnavailableView.search(text: query)
            } else {
                List(hits) { hit in
                    // 用 Button 的 borderless 样式：List 行里 .plain 会吞掉点击，
                    // borderless 是官方推荐的行内可点样式。
                    Button {
                        onOpen(hit.cardID)
                    } label: {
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
                    }
                    .buttonStyle(.borderless)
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
