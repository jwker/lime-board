import SwiftUI

/// Markdown 编辑弹窗。
///
/// 描述与评论共用这一个编辑器。编辑在弹窗里做，不在列表行里：
/// 列表行里的多行输入框收不到键盘输入（实测），Markdown 编辑还要放工具栏与预览，
/// 行里也放不下。
///
/// 版式照着视觉稿：顶部圆形叉、居中标题、右侧胶囊按钮；
/// 下面「写入 / 预览」分段；底部一条悬浮胶囊工具栏。
public struct MarkdownEditorSheet: View {
    /// 标题。
    public var title: String
    /// 确认按钮上的文字。
    public var confirmTitle: String
    /// 源文。
    @Binding public var text: String
    /// 点了确认。
    public var onConfirm: () -> Void
    /// 插图的选图与存图能力。没提供时不显示「插入图片」。
    public var attachments: MarkdownAttachments?

    @Environment(\.dismiss) private var dismiss

    public init(
        title: String,
        confirmTitle: String = "完成",
        text: Binding<String>,
        attachments: MarkdownAttachments? = nil,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.confirmTitle = confirmTitle
        self._text = text
        self.attachments = attachments
        self.onConfirm = onConfirm
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            MarkdownEditor(text: $text, attachments: attachments)
        }
        .background(Palette.detailSurface)
    }

    /// 顶栏：左边圆形叉，中间标题，右边胶囊按钮。
    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.detailInk)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Palette.detailSurface))
                    .overlay(Circle().strokeBorder(Palette.detailLineStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消")

            Spacer(minLength: 0)
            Text(title)
                .font(.headline)
                .foregroundStyle(Palette.detailInk)
            Spacer(minLength: 0)

            Button(confirmTitle) {
                onConfirm()
                dismiss()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(canConfirm ? .white : Palette.detailInk3)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Capsule().fill(canConfirm ? Palette.detailGreen : Palette.detailWash))
            .disabled(!canConfirm)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var canConfirm: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
