import SwiftUI
import UIKit

/// Markdown 源文的输入框。
///
/// 不用 SwiftUI 的 `TextEditor`：iOS 上没有能接住「粘贴」的 SwiftUI 钩子
/// （`onPasteCommand` 只标在 macOS 上用），粘图只能在文本视图这一层拦。
/// 这里包一层 `UITextView`，把编辑菜单里的「粘贴」与键盘的 ⌘V 都收到同一个入口。
struct MarkdownSourceTextView: UIViewRepresentable {
    /// 源文。
    @Binding var text: String
    /// 选区。`UITextView` 用的是 UTF-16 的 `NSRange`。
    @Binding var selection: NSRange?
    /// 剪贴板里有图时，这一下粘贴被接走。返回真表示吃掉了，文字不进入源文。
    var onPasteImage: () -> Bool

    func makeUIView(context: Context) -> PasteAwareTextView {
        let view = PasteAwareTextView()
        view.delegate = context.coordinator
        view.onPasteImage = onPasteImage
        view.font = .monospacedSystemFont(ofSize: UIFont.systemFontSize, weight: .regular)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textColor = UIColor(Palette.detailInk)
        // 源文里的记号要原样输进去：不自动纠错，也不把直引号换成弯引号。
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.text = text
        return view
    }

    func updateUIView(_ view: PasteAwareTextView, context: Context) {
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        context.coordinator.isApplyingUpdate = true
        defer { context.coordinator.isApplyingUpdate = false }
        if view.text != text {
            view.text = text
        }
        if let selection, view.selectedRange != selection {
            view.selectedRange = selection
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownSourceTextView
        /// 正在把 SwiftUI 的状态写进 UITextView；这时候回调回来的选中范围不要写回去。
        var isApplyingUpdate = false

        init(_ parent: MarkdownSourceTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingUpdate else { return }
            let range = textView.selectedRange
            // 回调可能发生在 SwiftUI 视图更新过程中（如 initial caret 布局），
            // 延后一轮再写绑定，避免 "Modifying state during view update"。
            Task { @MainActor [weak self] in
                guard let self, self.parent.selection != range else { return }
                self.parent.selection = range
            }
        }
    }
}

/// 认识图片粘贴的文本视图。
///
/// 剪贴板里只有图时，系统的文本视图不会把「粘贴」放进编辑菜单（它只认文字），
/// 所以两项都要自己补：菜单项能不能点、点了之后怎么处理。
final class PasteAwareTextView: UITextView {
    /// 剪贴板里有图时调用。返回真表示这一下被接走了。
    var onPasteImage: (() -> Bool)?

    /// 第一次进窗口时把光标放到文末。只做一次：之后用户自己挪，不再插手。
    private var hasPlacedCaret = false

    /// 打开就聚焦，光标落在文末：接着写就行，要重写就自己全选。
    ///
    /// 不设的话光标默认落在源文中间，输入会插到旧内容中间，
    /// 用户想加一句却变成两段混在一起。
    /// 进窗口之前抢焦点会失败，所以放在这里而不是 `makeUIView`。
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasPlacedCaret else { return }
        hasPlacedCaret = true
        becomeFirstResponder()
        selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    override func paste(_ sender: Any?) {
        if onPasteImage?() == true { return }
        super.paste(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // `hasImages` / `hasStrings` 只看类型，不读内容，不会触发系统的粘贴授权提示。
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }
}
