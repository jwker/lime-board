import SwiftUI

/// 弹窗的关闭入口。
///
/// iOS 用文字按钮（完成、取消），macOS 用叉。系统的 sheet 没有自动关闭件，
/// 叉要自己画：画在系统工具栏里，样式才和系统一致。
///
/// macOS 的表单弹窗（新建、重命名）没有工具栏，叉放在标题旁边。
public struct SheetCloseButton: View {
    /// iOS 上的文字；macOS 上用作提示与无障碍标签。
    public var title: String
    public var action: () -> Void

    public init(title: String = "完成", action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        #if os(macOS)
        Button(action: action) {
            Image(systemName: "xmark")
        }
        .help(title)
        .accessibilityLabel(title)
        #else
        Button(title, action: action)
        #endif
    }
}

extension View {
    /// 弹窗工具栏里的关闭入口。
    ///
    /// 位置固定在取消位：macOS 的 sheet 只画尾随组的工具栏，前导位整个不渲染，
    /// 所以叉就落在原来「完成」待的地方，位置不挪。
    public func sheetCloseButton(_ title: String = "完成", action: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetCloseButton(title: title, action: action)
            }
        }
    }
}
