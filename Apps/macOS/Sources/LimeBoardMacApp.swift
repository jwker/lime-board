import LimeBoardCore
import SwiftUI

@main
struct LimeBoardMacApp: App {
    @NSApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate

    @State private var model = MacAppModel()

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environment(model)
                // 最小尺寸放在内容上，配合 windowResizability 生效，避免窗口被拖到不可用。
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建空间") { model.createSpace(named: "新空间") }
                    .keyboardShortcut("n", modifiers: [.shift, .command])
                Button("新建看板") { model.createBoard(named: "新看板", background: .defaultSolid) }
                    .keyboardShortcut("n", modifiers: [.command])
                Divider()
                Button("回到看板列表") { model.path.removeAll() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }
        }
    }
}
