import SwiftUI

/// 弹窗顶栏：标题在左，操作按钮在右。
///
/// macOS 用这个。系统的 sheet 把标题放上面、工具栏放底部，标题与操作分家两处，
/// 读着不像一个整体；自己画一行，标题与操作才挨在一起。
///
/// iOS 不用这个：那边用系统的导航栏与工具栏，位置与手势都是系统的。
public struct SheetTopBar<Leading: View, Actions: View>: View {
    /// 左边的内容：通常是标题，搜索弹窗里是搜索框。
    @ViewBuilder public var leading: Leading
    @ViewBuilder public var actions: Actions

    public init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder actions: () -> Actions
    ) {
        self.leading = leading()
        self.actions = actions()
    }

    public var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 顶栏左侧的标题。
public struct SheetTitle: View {
    public var title: String

    public init(title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
    }
}

extension SheetTopBar where Leading == SheetTitle {
    /// 标题在左的顶栏。
    public init(title: String, @ViewBuilder actions: () -> Actions) {
        self.init(leading: { SheetTitle(title: title) }, actions: actions)
    }
}

/// 顶栏里的圆形图标按钮。macOS 的顶栏上只用这一种按钮。
public struct SheetCircleButton: View {
    public var systemImage: String
    /// 提示与无障碍标签。
    public var title: String
    public var action: () -> Void

    public init(systemImage: String, title: String, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.quaternary))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier("sheet-button-\(title)")
    }
}
