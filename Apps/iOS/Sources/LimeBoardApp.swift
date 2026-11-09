import LimeBoardCore
import SwiftUI

@main
struct LimeBoardApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-dragHarness") {
                DragHarnessView()
            } else {
                HomeView()
                    .environment(model)
            }
        }
    }
}

/// 应用级状态：只负责建立仓储，其余状态由各界面自己持有。
@MainActor
@Observable
final class AppModel {
    enum State {
        case ready(SwiftDataBoardRepository)
        case failed(String)
    }

    private(set) var state: State

    init() {
        do {
            let repository = try ModelContainerFactory.makeRepository()
            if ProcessInfo.processInfo.arguments.contains("-seedDemo") {
                try? DemoSeeder.seed(into: repository)
            }
            state = .ready(repository)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
    }
}
