import LimeBoardCore
import SwiftUI

/// 归档列表的侧边栏加详情两栏：左边选空间，右边看这个空间归档了什么。
///
/// macOS 用这个，诊断页也是同一套语言：左边选分组，右边看这一组的信息。
#if os(macOS)
struct ArchiveSidebarLayout: View {
    let model: ArchiveModel
    let onRestored: () -> Void

    /// 侧边栏上的空间：有归档物的空间，加上已归档但下面没有归档物的空间。
    private struct SpaceEntry: Identifiable {
        let id: UUID
        let name: String
        let isArchived: Bool
        let hasItems: Bool
    }

    @State private var selection: UUID?

    private var spaces: [SpaceEntry] {
        var entries = model.groups.map { group in
            SpaceEntry(
                id: group.id,
                name: group.spaceName,
                isArchived: group.isArchived,
                hasItems: !group.isEmpty
            )
        }
        let known = Set(entries.map(\.id))
        for space in model.archivedSpaces where !known.contains(space.id) {
            entries.append(
                SpaceEntry(id: space.id, name: space.name, isArchived: true, hasItems: false)
            )
        }
        return entries
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(spaces) { entry in
                    Text(entry.name).tag(entry.id)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 170)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let entry = current {
                        header(entry)
                        ForEach(model.groups.filter { $0.id == entry.id }) { group in
                            groupsOf(group)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            }
        }
        .onAppear { selection = spaces.first?.id }
    }

    private var current: SpaceEntry? {
        let id = selection ?? spaces.first?.id
        return spaces.first { $0.id == id } ?? spaces.first
    }

    /// 空间名与「恢复这个空间」。
    private func header(_ entry: SpaceEntry) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name)
                    .font(.title3.weight(.semibold))
                if entry.isArchived {
                    Text("这个空间已归档")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if entry.isArchived {
                Button("恢复这个空间") {
                    model.restore(space: entry.id)
                    onRestored()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("restore-space-\(entry.name)")
            }
        }
    }

    /// 一个空间下面按种类分的四组。
    @ViewBuilder
    private func groupsOf(_ group: ArchiveModel.Group) -> some View {
        if !group.boards.isEmpty {
            kindGroup("看板", items: group.boards.map {
                ArchiveRow(id: $0.id, name: $0.name, detail: "\($0.cardCount) 张卡片", archivedAt: $0.archivedAt)
            }, restore: model.restore(board:))
        }
        if !group.columns.isEmpty {
            kindGroup("列", items: group.columns.map {
                ArchiveRow(id: $0.id, name: $0.name, detail: "\($0.cardCount) 张卡片", archivedAt: $0.archivedAt)
            }, restore: model.restore(column:))
        }
        if !group.cards.isEmpty {
            kindGroup("卡片", items: group.cards.map {
                ArchiveRow(id: $0.id, name: $0.title, detail: "", archivedAt: $0.archivedAt)
            }, restore: model.restore(card:))
        }
        if !group.labels.isEmpty {
            kindGroup("标签", items: group.labels.map {
                ArchiveRow(id: $0.id, name: $0.name.isEmpty ? "未命名标签" : $0.name, detail: "", archivedAt: $0.archivedAt)
            }, restore: model.restore(label:))
        }
    }

    private func kindGroup(_ title: String, items: [ArchiveRow], restore: @escaping (UUID) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().opacity(0.4) }
                    row(item) {
                        restore(item.id)
                        onRestored()
                    }
                }
            }
            .background(Palette.cardSurface, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func row(_ item: ArchiveRow, restore: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                if !item.detail.isEmpty || item.archivedAt != nil {
                    HStack(spacing: 4) {
                        if !item.detail.isEmpty {
                            Text(item.detail)
                        }
                        if let archivedAt = item.archivedAt {
                            if !item.detail.isEmpty {
                                Text("·")
                            }
                            Text(ArchiveTimeFormat.text(archivedAt))
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("恢复", action: restore)
                .font(.footnote)
                .accessibilityIdentifier("restore-\(item.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

/// 归档列表里的一条记录。
struct ArchiveRow: Identifiable {
    let id: UUID
    let name: String
    let detail: String
    let archivedAt: Date?
}
#endif
