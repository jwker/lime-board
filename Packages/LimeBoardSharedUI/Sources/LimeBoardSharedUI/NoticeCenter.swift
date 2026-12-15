import Foundation
import SwiftUI

/// 应用级的失败提示。写操作失败时不再静默吞掉，而是报到最近的一个弹窗里。
@MainActor
@Observable
public final class NoticeCenter {
    public struct Notice: Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var title: String
        public var message: String

        public init(title: String, message: String) {
            self.title = title
            self.message = message
        }
    }

    public private(set) var current: Notice?

    public init() {}

    public func report(_ message: String, title: String = "操作没有完成") {
        current = Notice(title: title, message: message)
    }

    public func report(_ error: Error, title: String = "操作没有完成") {
        let message = error.localizedDescription
        current = Notice(title: title, message: message.isEmpty ? "发生未知错误" : message)
    }

    public func clear() {
        current = nil
    }
}

/// 把提示中心的当前错误显示成一个弹窗。挂在页面根部即可。
public struct NoticeAlertModifier: ViewModifier {
    @Bindable var notices: NoticeCenter

    public func body(content: Content) -> some View {
        content.alert(
            notices.current?.title ?? "",
            isPresented: Binding(
                get: { notices.current != nil },
                set: { if !$0 { notices.clear() } }
            )
        ) {
            Button("好") { notices.clear() }
        } message: {
            Text(notices.current?.message ?? "")
        }
    }
}

extension View {
    public func noticeAlert(_ notices: NoticeCenter) -> some View {
        modifier(NoticeAlertModifier(notices: notices))
    }
}
