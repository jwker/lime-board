import LimeBoardCore
import Foundation
import Observation

/// macOS 主窗口的状态：仓储、侧边栏数据与选中项。
@MainActor
@Observable
final class MacAppModel {
    enum State {
        case ready(SwiftDataBoardRepository)
        case failed(String)
    }

    private(set) var state: State
    private(set) var spaces: [SpaceSummary] = []
    private(set) var boardsBySpace: [UUID: [BoardSummary]] = [:]
    private(set) var columns: [ColumnSummary] = []
    private(set) var cardsByColumn: [UUID: [CardSummary]] = [:]
    private(set) var currentBoard: BoardSummary?

    var selectedSpaceID: UUID?
    var selectedBoardID: UUID? {
        didSet { reloadBoard() }
    }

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
        reload()
        if ProcessInfo.processInfo.arguments.contains("-openFirstBoard"),
           let first = boardsBySpace.values.first?.first {
            selectedBoardID = first.id
        }
    }

    var repository: SwiftDataBoardRepository? {
        if case .ready(let repository) = state { return repository }
        return nil
    }

    var failureMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    func reload() {
        guard let repository else { return }
        spaces = (try? repository.spaceList()) ?? []
        var map: [UUID: [BoardSummary]] = [:]
        for space in spaces {
            map[space.id] = (try? repository.boards(in: space.id)) ?? []
        }
        boardsBySpace = map
        if selectedSpaceID == nil { selectedSpaceID = spaces.first?.id }
        // 没有选中看板时自动打开第一个，避免主窗口停在空状态。
        if selectedBoardID == nil {
            selectedBoardID = spaces.first.flatMap { boardsBySpace[$0.id]?.first?.id }
        }
        reloadBoard()
    }

    func reloadBoard() {
        guard let repository, let boardID = selectedBoardID else {
            currentBoard = nil
            columns = []
            cardsByColumn = [:]
            return
        }
        currentBoard = try? repository.board(boardID)
        columns = (try? repository.columns(in: boardID)) ?? []
        var map: [UUID: [CardSummary]] = [:]
        for column in columns {
            map[column.id] = (try? repository.cards(inColumn: column.id)) ?? []
        }
        cardsByColumn = map
        try? repository.openBoard(boardID)
    }

    func createSpace() {
        guard let repository else { return }
        _ = try? repository.createSpace(name: "新空间")
        reload()
    }

    func createBoard() {
        guard let repository, let spaceID = selectedSpaceID else { return }
        let boardID = try? repository.createBoard(name: "新看板", in: spaceID, background: .defaultSolid)
        reload()
        selectedBoardID = boardID
    }

    func createColumn() {
        guard let repository, let boardID = selectedBoardID else { return }
        _ = try? repository.createColumn(name: "新列", in: boardID)
        reloadBoard()
    }

    func addCard() {
        guard let repository, let columnID = columns.first?.id else { return }
        _ = try? repository.createCard(title: "新卡片", in: columnID)
        reloadBoard()
    }
}
