import LimeBoardCore
import SwiftUI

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
        NavigationStack {
            Form {
                TextField(placeholder, text: $text)
                    .accessibilityIdentifier("prompt-field")
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) {
                        onConfirm(trimmed)
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("prompt-confirm")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 160)
        #endif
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
        NavigationStack {
            Form {
                Section {
                    TextField("看板名称", text: $name)
                        .accessibilityIdentifier("board-name-field")
                }
                Section("背景") {
                    HStack(spacing: 12) {
                        ForEach(quickOptions, id: \.title) { option in
                            Button {
                                background = option.background
                            } label: {
                                VStack(spacing: 6) {
                                    swatch(for: option.background)
                                    Text(option.title)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("board-bg-\(option.title)")
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("新建看板")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onCreate(trimmed, background ?? .defaultSolid)
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("board-create")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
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
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(onSubmit)
                #if os(macOS)
                .onExitCommand(perform: onCancel)
                #endif
                .accessibilityIdentifier("inline-field")

            HStack(spacing: 10) {
                Button(submitTitle, action: onSubmit)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("取消", action: onCancel)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .font(.caption)
        }
        .padding(8)
        .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.corner))
        .onAppear { focused = true }
    }
}
