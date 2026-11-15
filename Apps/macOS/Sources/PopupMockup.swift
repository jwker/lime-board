import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 临时的设计稿：弹窗内容的三套排版。看完就删。
struct PopupMockup: View {
    enum Variant: String {
        case cards = "cards"
        case summary = "summary"
        case sidebar = "sidebar"
    }

    let variant: Variant

    var body: some View {
        Group {
            switch variant {
            case .cards: CardsVariant()
            case .summary: SummaryVariant()
            case .sidebar: SidebarVariant()
            }
        }
        .frame(width: 720)
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.columnSurface)
    }
}

// MARK: - 假数据

private struct Fact: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    let mono: Bool
}

private enum Facts {
    static let status: [Fact] = [
        Fact(label: "当前", value: "仅保存在本机", mono: false),
        Fact(label: "来源", value: "同步配置", mono: false)
    ]
    static let config: [Fact] = [
        Fact(label: "配置", value: "local", mono: true),
        Fact(label: "容器", value: "无", mono: true),
        Fact(label: "环境", value: "由签名描述文件决定", mono: false),
        Fact(label: "账号", value: "仅保存在本机", mono: false)
    ]
    static let local: [Fact] = [
        Fact(label: "数据库", value: "/Users/jiangjiang/Library/Containers/com.jiangweiku.limeboard.mac/Data/Library/Application Support/LimeBoard-local.store", mono: true),
        Fact(label: "大小", value: "3.4 MB", mono: true),
        Fact(label: "图片目录", value: "/Users/jiangjiang/Library/Containers/com.jiangweiku.limeboard.mac/Data/Library/Application Support/media-local", mono: true),
        Fact(label: "图片占用", value: "12.1 MB", mono: true)
    ]
    static let ownership: [Fact] = [
        Fact(label: "记录", value: "尚未记录", mono: false)
    ]
}

// MARK: - A：分组卡片

private struct CardsVariant: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("同步状态", Facts.status)
                section("同步配置", Facts.config)
                section("本机数据", Facts.local)
                section("账号归属", Facts.ownership)
            }
            .padding(20)
        }
    }

    private func section(_ title: String, _ facts: [Fact]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                    if index > 0 {
                        Divider().opacity(0.4)
                    }
                    row(fact)
                }
            }
            .padding(.vertical, 4)
            .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.06))
            }
        }
    }

    private func row(_ fact: Fact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(fact.label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            Text(fact.value)
                .font(fact.mono ? .callout.monospaced() : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - B：概览 + 折叠明细

private struct SummaryVariant: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 10, height: 10)
                        Text("仅保存在本机")
                            .font(.title2.weight(.semibold))
                    }
                    Text("当前配置不连 iCloud，数据只留在本机")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(
                    LinearGradient(
                        colors: [Color.orange.opacity(0.16), Color.orange.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16)
                )

                HStack(spacing: 12) {
                    tile("配置", "local", mono: true)
                    tile("容器", "无", mono: true)
                    tile("账号", "仅保存在本机", mono: false)
                }

                DisclosureGroup(isExpanded: .constant(true)) {
                    factRows(Facts.local)
                } label: {
                    Text("本机数据").font(.headline)
                }
                .padding(16)
                .background(Palette.cardSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))

                disclosure("账号归属", Facts.ownership)
            }
            .padding(20)
        }
    }

    private func tile(_ label: String, _ value: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(mono ? .callout.monospaced() : .callout.weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.06))
        }
    }

    private func disclosure(_ title: String, _ facts: [Fact]) -> some View {
        DisclosureGroup {
            factRows(facts)
                .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 14))
                .padding(.top, 8)
        } label: {
            Text(title)
                .font(.headline)
        }
        .padding(16)
        .background(Palette.cardSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }

    private func factRows(_ facts: [Fact]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 { Divider().opacity(0.4) }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(fact.label)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 76, alignment: .leading)
                    Text(fact.value)
                        .font(fact.mono ? .callout.monospaced() : .callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
        }
    }
}

// MARK: - C：侧边栏 + 详情

private struct SidebarVariant: View {
    private enum Section: String, CaseIterable, Identifiable {
        case status = "同步状态"
        case config = "同步配置"
        case local = "本机数据"
        case ownership = "账号归属"
        var id: String { rawValue }
        var facts: [Fact] {
            switch self {
            case .status: Facts.status
            case .config: Facts.config
            case .local: Facts.local
            case .ownership: Facts.ownership
            }
        }
    }

    @State private var selection: Section = .status

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(Section.allCases) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 180)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(selection.rawValue)
                        .font(.title3.weight(.semibold))
                        .padding(.bottom, 14)
                    ForEach(Array(selection.facts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 { Divider().opacity(0.4) }
                        HStack(alignment: .firstTextBaseline, spacing: 20) {
                            Text(fact.label)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 90, alignment: .leading)
                            Text(fact.value)
                                .font(fact.mono ? .callout.monospaced() : .callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10)
                    }
                }
                .padding(22)
            }
        }
    }
}
