import LimeBoardCore
import SwiftUI

/// 卡片详情的「属性」弹层。
///
/// 位置、标签、清单、到期日四项，每项右侧「编辑」。点「编辑」再开一层做具体操作。
///
/// 这几项原来直接铺在详情页上，页面里就没别的内容了。收到弹层里之后，
/// 详情页只剩卡片正面、描述与评论。
public struct CardDetailPropertiesSheet: View {
    @Bindable private var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss
    /// 正在编辑哪一项。
    @State private var editing: Property?

    /// 一项属性。
    private enum Property: String, CaseIterable, Identifiable {
        case location, labels, checklists, dueDate

        var id: String { rawValue }

        var title: String {
            switch self {
            case .location: return "位置"
            case .labels: return "标签"
            case .checklists: return "清单"
            case .dueDate: return "到期日"
            }
        }
    }

    public init(model: CardDetailModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(Property.allCases) { property in
                    HStack {
                        Text(property.title)
                            .foregroundStyle(Palette.detailInk)
                        Spacer()
                        Button("编辑") {
                            editing = property
                        }
                        .font(.callout)
                        .foregroundStyle(Palette.detailAccent)
                    }
                    .listRowBackground(Palette.detailSurface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Palette.detailSurface)
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // 不加 glassEffect：iOS 27 的工具栏按钮本身就带玻璃圆底，
                    // 再加一层就是两圈描边。
                    // 不定尺寸：系统工具栏按钮的玻璃形状是胶囊形的，
                    // 塞一个方框进去加上系统的横向内边距，宽度就大于高度，圆变椭圆。
                    // 让系统按内容定形状，才是正圆。
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.detailInk)
                    }
                    .accessibilityLabel("取消")
                }
            }
            .sheet(item: $editing) { property in
                editor(for: property)
            }
        }
    }

    /// 具体某一项的编辑弹层。
    @ViewBuilder
    private func editor(for property: Property) -> some View {
        switch property {
        case .location:
            LocationEditor(model: model)
        case .labels:
            LabelEditor(model: model)
        case .checklists:
            ChecklistEditor(model: model)
        case .dueDate:
            DueDateEditor(model: model)
        }
    }
}

/// 位置编辑：当前所在列，以及本看板的其他列。
private struct LocationEditor: View {
    @Bindable var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetScaffold(title: "选择位置") {
            VStack(alignment: .leading, spacing: 0) {
                GroupHeader("当前位置")
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.detail?.boardName ?? "")
                        .font(.body)
                    Text(model.detail?.columnName ?? "")
                        .font(.footnote)
                        .foregroundStyle(Palette.detailInk2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                GroupHeader("选择位置")
                ForEach(model.columns) { column in
                    Button {
                        model.move(to: column.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(column.name)
                                .foregroundStyle(Palette.detailInk)
                            Spacer()
                            if column.id == model.detail?.columnID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Palette.detailInk3)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 标签编辑：已选与可选两组。
private struct LabelEditor: View {
    @Bindable var model: CardDetailModel
    @Environment(\.dismiss) private var dismiss

    private var attachedIDs: Set<UUID> {
        Set((model.detail?.labels ?? []).map(\.id))
    }

    var body: some View {
        SheetScaffold(title: "标签") {
            VStack(alignment: .leading, spacing: 0) {
                if !(model.detail?.labels.isEmpty ?? true) {
                    GroupHeader("已选标签")
                    ForEach(model.detail?.labels ?? []) { label in
                        HStack {
                            Color(hex: label.colorHex)
                                .frame(width: 10, height: 10)
                                .clipShape(Circle())
                            Text(label.name)
                                .foregroundStyle(Palette.detailInk)
                            Spacer()
                            Button {
                                model.toggle(label.id)
                            } label: {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Palette.detailInk3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("取消选中 \(label.name)")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }

                // 可选标签这一组只在有得选的时候出现，没有就整个不显示，
                // 免得只剩一个空的组标题。
                if model.boardLabels.contains(where: { !attachedIDs.contains($0.id) }) {
                    GroupHeader("可选标签")
                }
                ForEach(model.boardLabels.filter { !attachedIDs.contains($0.id) }) { label in
                    Button {
                        model.toggle(label.id)
                    } label: {
                        HStack {
                            Color(hex: label.colorHex)
                                .frame(width: 10, height: 10)
                                .clipShape(Circle())
                            Text(label.name.isEmpty ? "未命名标签" : label.name)
                                .foregroundStyle(Palette.detailInk)
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(Palette.detailAccent)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }

                // 新建标签。看板上一个标签都没有时，这一段是唯一的出路，
                // 放在最下面但也放在最显眼的位置。
                GroupHeader("新建标签")
                HStack(spacing: 10) {
                    TextField("标签名", text: $model.newLabelName)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(Palette.detailInk)
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(Palette.detailSurface, in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(Palette.detailLineStrong, lineWidth: 1)
                        }
                    ColorPicker("", selection: Binding(
                        get: { Color(hex: model.newLabelColor) },
                        set: { model.newLabelColor = $0.hexString }
                    ))
                    .labelsHidden()
                    Button("添加") { model.createAndAttachLabel() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(
                            Capsule().fill(
                                model.newLabelName.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Palette.detailWash : Palette.detailAccent
                            )
                        )
                        .disabled(model.newLabelName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if model.boardLabels.isEmpty {
                    Text("这块看板还没有标签。在上面新建一个，就能贴到卡片上。")
                        .font(.footnote)
                        .foregroundStyle(Palette.detailInk3)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                }
            }
        }
    }
}

/// 清单编辑：每个清单一张卡片，条目可以勾选与删除。
private struct ChecklistEditor: View {
    @Bindable var model: CardDetailModel

    var body: some View {
        SheetScaffold(title: "清单") {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(model.detail?.checklists ?? []) { checklist in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(checklist.title)
                            .font(.headline)
                            .foregroundStyle(Palette.detailInk)
                        ForEach(checklist.items) { item in
                            HStack(spacing: 10) {
                                Button {
                                    model.toggleItem(item.id)
                                } label: {
                                    Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(item.isCompleted ? Palette.completion : Palette.detailInk3)
                                }
                                .buttonStyle(.plain)
                                Text(item.text)
                                    .font(.body)
                                    .strikethrough(item.isCompleted)
                                    .foregroundStyle(item.isCompleted ? Palette.detailInk3 : Palette.detailInk)
                                Spacer()
                                Button {
                                    model.deleteItem(item.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(Palette.detailInk3)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                        HStack(spacing: 8) {
                            TextField("添加条目", text: Binding(
                                get: { model.itemDrafts[checklist.id] ?? "" },
                                set: { model.itemDrafts[checklist.id] = $0 }
                            ))
                            .textFieldStyle(.plain)
                            .font(.footnote)
                            .foregroundStyle(Palette.detailInk)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(Palette.detailSurface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Palette.detailLineStrong, lineWidth: 1)
                            }
                            Button("加入") { model.addItem(to: checklist.id) }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Palette.detailInk2)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(Capsule().fill(Palette.detailWash))
                        }
                    }
                    .padding(14)
                    .background(Palette.detailSurface, in: RoundedRectangle(cornerRadius: Metrics.corner))
                }

                Button {
                    model.addChecklist()
                } label: {
                    Label("添加清单", systemImage: "plus")
                        .font(.body)
                        .foregroundStyle(Palette.detailAccent)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
    }
}

/// 到期日编辑：日期选择器加清除。
private struct DueDateEditor: View {
    @Bindable var model: CardDetailModel

    var body: some View {
        SheetScaffold(title: "到期日") {
            VStack(alignment: .leading, spacing: 16) {
                if let due = model.detail?.dueDate {
                    DatePicker("日期", selection: Binding(
                        get: { due },
                        set: { model.setDueDate($0) }
                    ), displayedComponents: .date)
                    .labelsHidden()
                    Button("清除到期日") { model.setDueDate(nil) }
                        .font(.callout)
                        .foregroundStyle(Palette.detailAccent)
                } else {
                    Text("这张卡片还没有到期日。")
                        .font(.body)
                        .foregroundStyle(Palette.detailInk2)
                    Button("设成今天") {
                        model.setDueDate(Calendar.current.startOfDay(for: .now))
                    }
                    .font(.callout)
                    .foregroundStyle(Palette.detailAccent)
                }
            }
            .padding(16)
        }
    }
}

/// 弹层的公共骨架：顶部圆形叉与标题，下面是内容。
private struct SheetScaffold<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                content()
            }
            .background(Palette.detailSurface)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // 不加 glassEffect：iOS 27 的工具栏按钮本身就带玻璃圆底，
                    // 再加一层就是两圈描边。
                    // 不定尺寸：系统工具栏按钮的玻璃形状是胶囊形的，
                    // 塞一个方框进去加上系统的横向内边距，宽度就大于高度，圆变椭圆。
                    // 让系统按内容定形状，才是正圆。
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.detailInk)
                    }
                    .accessibilityLabel("取消")
                }
            }
        }
    }
}

/// 分组标题。灰底，浅色字。
private struct GroupHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(Palette.detailInk2)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.detailWash)
    }
}
