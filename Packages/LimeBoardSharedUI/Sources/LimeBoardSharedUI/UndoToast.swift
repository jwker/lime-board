import LimeBoardCore
import SwiftUI

/// 撤销提示条的状态。
public enum UndoPromptState: Equatable {
    /// 没有提示。
    case hidden
    /// 一个待撤销的动作：一句文案加「撤销」按钮。
    case action(String)
    /// 撤销失败：显示原因，没有按钮。
    case failure(String)
}

/// 撤销提示的宿主。把撤销中心的动作翻译成一句文案，管住它的出现、消失与失败原因。
///
/// 生存期由撤销中心负责，这里只负责在动作到期后把提示条收起来。
@MainActor
@Observable
public final class UndoPrompt {
    public private(set) var state: UndoPromptState = .hidden

    private let center: UndoCenter
    private var expiryTask: Task<Void, Never>?

    public init(center: UndoCenter) {
        self.center = center
    }

    /// 记住一个可撤销的动作，提示条重新计时。
    public func register(_ action: UndoAction) {
        center.register(action)
        state = .action(UndoPrompt.text(for: action))
        scheduleExpiry()
    }

    /// 执行撤销。成功就收起提示条，失败就把原因留在提示条里，不静默消失。
    @discardableResult
    public func undo() -> UndoOutcome {
        expiryTask?.cancel()
        let outcome = center.undo()
        switch outcome {
        case .restored:
            state = .hidden
        case .failed(let failure):
            state = .failure(failure.message)
            scheduleHide(after: 3)
        }
        return outcome
    }

    /// 作废撤销入口：提示条消失，这个动作也不再能撤销。
    public func clear() {
        expiryTask?.cancel()
        center.clear()
        state = .hidden
    }

    /// 动作对应的提示文案。
    public static func text(for action: UndoAction) -> String {
        switch action {
        case .move: return "已移动卡片"
        case .archive(_, let name): return "已归档「\(name)」"
        }
    }

    // MARK: - 计时

    /// 动作到期后收起提示条。剩余时间由撤销中心给出，这里不记第二份生存期。
    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard let remaining = center.remaining, remaining > 0 else { break }
                try? await Task.sleep(for: .seconds(remaining))
                if Task.isCancelled { break }
                if center.pending == nil { break }
            }
            guard !Task.isCancelled else { return }
            center.clear()
            state = .hidden
        }
    }

    /// 失败原因停留一会儿再收起。
    private func scheduleHide(after seconds: TimeInterval) {
        expiryTask?.cancel()
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            state = .hidden
        }
    }
}

/// 撤销提示条：一行文案加一个「撤销」按钮。
public struct UndoToast: View {
    public var message: String
    /// 为 nil 时不显示「撤销」按钮（失败原因就是这么显示的）。
    public var onUndo: (() -> Void)?

    public init(message: String, onUndo: (() -> Void)? = nil) {
        self.message = message
        self.onUndo = onUndo
    }

    public var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let onUndo {
                Button("撤销", action: onUndo)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("undo-toast-button")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("undo-toast")
    }
}

/// 把撤销提示条叠在内容底部。
///
/// 浮层不推内容：内容的位置不动，提示条盖在上面。提示条之外的区域不吃触摸，
/// 所以底部的胶囊工具栏照样能点。
public struct UndoToastModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    let prompt: UndoPrompt?
    /// 提示条下方的留白，用来避开底部工具栏。
    let bottomInset: CGFloat
    /// 撤销之后调用，界面据此重读数据。
    let onUndo: (UndoOutcome) -> Void

    public func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    toast
                        // 宽屏上只占中间一段，不拉成横条。
                        .frame(maxWidth: 420)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, bottomInset + 12)
            }
            .animation(.snappy(duration: 0.25), value: prompt?.state)
            .onChange(of: scenePhase) { _, phase in
                // 进后台就作废：回到前台时不该还留着一个语义不明的撤销入口。
                if phase != .active { prompt?.clear() }
            }
    }

    @ViewBuilder
    private var toast: some View {
        if let prompt {
            switch prompt.state {
            case .hidden:
                EmptyView()
            case .action(let message):
                UndoToast(message: message) {
                    onUndo(prompt.undo())
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            case .failure(let message):
                UndoToast(message: message)
                    .transition(.opacity)
            }
        }
    }
}

extension View {
    /// 在内容底部叠一条撤销提示条。
    ///
    /// - Parameters:
    ///   - prompt: 提示的宿主。传 nil 时不显示任何东西。
    ///   - bottomInset: 提示条下方的留白，用来避开底部工具栏。
    ///   - onUndo: 撤销之后调用，界面据此重读数据。
    public func undoToast(
        _ prompt: UndoPrompt?,
        bottomInset: CGFloat = 0,
        onUndo: @escaping (UndoOutcome) -> Void = { _ in }
    ) -> some View {
        modifier(UndoToastModifier(prompt: prompt, bottomInset: bottomInset, onUndo: onUndo))
    }
}
