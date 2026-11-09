import LimeBoardCore
import SwiftUI

@main
struct LimeBoardMacApp: App {
    @State private var model = MacAppModel()

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建空间") { model.createSpace() }
                    .keyboardShortcut("n", modifiers: [.shift, .command])
                Button("新建看板") { model.createBoard() }
                    .keyboardShortcut("n", modifiers: [.command])
                    .disabled(model.selectedSpaceID == nil)
                Divider()
                Button("新建列") { model.createColumn() }
                    .disabled(model.selectedBoardID == nil)
                Button("添加卡片") { model.addCard() }
                    .disabled(model.selectedBoardID == nil)
            }
        }
    }
}
