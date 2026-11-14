import LimeBoardCore
import SwiftUI

/// 提示框里的输入框样式。
///
/// iOS 按设计稿自绘（圆角面板 + 描边）；macOS 用系统的输入框，
/// 那样才和系统弹窗是同一套长相。
private struct PromptFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        content
            .textFieldStyle(.plain)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.corner)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
            }
        #endif
    }
}

/// 名称输入对话框：新建与重命名共用。名称为空时确认按钮置灰。
public struct TextPromptSheet: View {
    public var title: String
    public var placeholder: String
    public var confirmTitle: String
    public var onConfirm: (String) -> Void

    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    public init(
        title: String,
        placeholder: String = "",
        initialText: String = "",
        confirmTitle: String = "创建",
        onConfirm: @escaping (String) -> Void
    ) {
        self.title = title
        self.placeholder = placeholder
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        _text = State(initialValue: initialText)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        promptPanel
            .frame(minWidth: 320)
            #if os(iOS)
            .presentationDetents([.height(210)])
            .presentationDragIndicator(.hidden)
            .presentationBackground(Palette.cardSurfaceElevated)
            #endif
    }

    /// 面板内容：标题、输入框、按钮行。不用系统 Form：小窗是 macOS 表单弹窗的惯例。
    private var promptPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            titleRow

            TextField(placeholder, text: $text)
                .modifier(PromptFieldChrome())
                .onSubmit(confirm)
                .accessibilityIdentifier("prompt-field")

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                #if !os(macOS)
                Button("取消") { dismiss() }
                    .foregroundStyle(.secondary)
                #endif
                Button(confirmTitle, action: confirm)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("prompt-confirm")
            }
        }
        .padding(20)
        .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.corner + 4))
    }

    /// 标题行。macOS 上右边放一个叉：表单弹窗没有工具栏，叉只能放这儿。
    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.headline)
            Spacer(minLength: 0)
            #if os(macOS)
            SheetCircleButton(systemImage: "xmark", title: "取消") { dismiss() }
            #endif
        }
    }

    private func confirm() {
        let name = trimmed
        guard !name.isEmpty else { return }
        onConfirm(name)
        dismiss()
    }
}

/// 新建看板：名称 + 背景快捷项（含「稍后设置」）。
public struct BoardCreateSheet: View {
    public var onCreate: (String, BoardBackground) -> Void

    @State private var name: String = ""
    @State private var background: BoardBackground?
    @Environment(\.dismiss) private var dismiss

    public init(onCreate: @escaping (String, BoardBackground) -> Void) {
        self.onCreate = onCreate
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 快捷项：渐变一个、纯色两个、稍后设置一个。
    private var quickOptions: [(title: String, background: BoardBackground?)] {
        [
            ("渐变", .gradient(BackgroundCatalog.gradients.first?.id ?? "meadow")),
            ("绿", .solid(BackgroundCatalog.solids[2])),
            ("蓝", .solid(BackgroundCatalog.solids[0])),
            ("稍后设置", nil)
        ]
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            titleRow

            TextField("看板名称", text: $name)
                .modifier(PromptFieldChrome())
                .onSubmit(create)
                .accessibilityIdentifier("board-name-field")

            VStack(alignment: .leading, spacing: 8) {
                Text("背景")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    ForEach(quickOptions, id: \.title) { option in
                        Button {
                            background = option.background
                        } label: {
                            VStack(spacing: 5) {
                                swatch(for: option.background)
                                Text(option.title)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("board-bg-\(option.title)")
                    }
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                #if !os(macOS)
                Button("取消") { dismiss() }
                    .foregroundStyle(.secondary)
                #endif
                Button("创建", action: create)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("board-create")
            }
        }
        .padding(20)
        .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.corner + 4))
        .frame(minWidth: 360)
        #if os(iOS)
        .presentationDetents([.height(330)])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Palette.cardSurfaceElevated)
        #endif
    }

    /// 标题行。macOS 上右边放一个叉：表单弹窗没有工具栏，叉只能放这儿。
    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("新建看板")
                .font(.headline)
            Spacer(minLength: 0)
            #if os(macOS)
            SheetCircleButton(systemImage: "xmark", title: "取消") { dismiss() }
            #endif
        }
    }

    private func create() {
        let name = trimmed
        guard !name.isEmpty else { return }
        onCreate(name, background ?? .defaultSolid)
        dismiss()
    }

    @ViewBuilder
    private func swatch(for background: BoardBackground?) -> some View {
        let isSelected = self.background == background
        RoundedRectangle(cornerRadius: Metrics.corner)
            .fill(Color.clear)
            .frame(width: 56, height: 34)
            .background { fill(for: background) }
            .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Metrics.corner)
                        .strokeBorder(Color.primary, lineWidth: 2)
                }
            }
    }

    @ViewBuilder
    private func fill(for background: BoardBackground?) -> some View {
        switch background?.kind {
        case .gradient:
            BackgroundCatalog.linearGradient(for: background?.gradientID)
        case .solid:
            Color(hex: background?.colorHex ?? BackgroundStyle.fallbackHex)
        default:
            Color(white: 0.88)
        }
    }
}

/// 内联名称输入：回车提交，Esc 取消。用于新建列、新建卡片与列改名。
public struct InlineNameField: View {
    @Binding public var text: String
    public var placeholder: String
    public var submitTitle: String
    public var onSubmit: () -> Void
    public var onCancel: () -> Void

    @FocusState private var focused: Bool

    public init(
        text: Binding<String>,
        placeholder: String,
        submitTitle: String = "添加",
        onSubmit: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        _text = text
        self.placeholder = placeholder
        self.submitTitle = submitTitle
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 单行输入：多行 TextField 的回车会换行而不是提交。
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("inline-field")
                // 看板背景会把整棵子树的前景色设成白色（深色背景时），
                // 不显式指定的话输入的文字会变成白底白字。
                .foregroundStyle(Color.primary)
                .tint(.accentColor)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                // 失去焦点时收尾：有内容就当提交，空内容当取消。
                .onChange(of: focused) { _, isFocused in
                    guard !isFocused else { return }
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        onCancel()
                    } else {
                        onSubmit()
                    }
                }

            #if os(macOS)
            // macOS 没有回车之外的提交手势，保留按钮行。
            HStack(spacing: 10) {
                Button(submitTitle, action: onSubmit)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("inline-submit")
                Button("取消", action: onCancel)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("inline-cancel")
                Spacer(minLength: 0)
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            #else
            Text("回车保存，点空白处结束")
                .font(.caption2)
                .foregroundStyle(.secondary)
            #endif
        }
        .padding(8)
        .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.corner))
        .onAppear { focused = true }
    }
}
