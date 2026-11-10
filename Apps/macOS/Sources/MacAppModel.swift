import LimeBoardCore
import LimeBoardSharedUI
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
    let imageStore: ImageStore?
    let images: MediaImages

    /// 截图与冒烟测试用：启动后自动打开第一张卡片。
    var openFirstCardAfterLaunch = false
    var selectedSpaceID: UUID?
    var selectedBoardID: UUID? {
        didSet { reloadBoard() }
    }

    init() {
        let store = (try? ImageStore.defaultRoot()).map(ImageStore.init(root:))
        imageStore = store
        images = MediaImages(store: store)
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-resetStore") {
                try? ModelContainerFactory.eraseStore()
            }
            let repository = try ModelContainerFactory.makeRepository()
            if args.contains("-seedDemo") {
                try? DemoSeeder.seed(
                    into: repository,
                    imageStore: args.contains("-seedImages") ? store : nil
                )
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
        if ProcessInfo.processInfo.arguments.contains("-openFirstCard") {
            openFirstCardAfterLaunch = true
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

    /// 用户从磁盘选了一张背景图：复制进应用目录、生成模糊底图，再写回看板。
    func setBackgroundImage(from url: URL) {
        guard let repository, let store = imageStore, let boardID = selectedBoardID else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        guard let original = try? store.saveOriginal(data, in: .backgrounds) else { return }
        try? store.saveBlurredBackground(data, name: original.name)
        try? repository.setBackground(.image(original.name), for: boardID)
        reloadBoard()
    }

    /// 用户选的卡片封面：复制进应用目录、生成缩略图，再写回卡片。
    func setCoverImage(from url: URL, for detail: CardDetailModel) {
        guard let store = imageStore else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let original = try? store.saveOriginal(data, in: .covers) else { return }
        try? store.saveThumbnail(data, name: original.name)
        detail.setCover(name: original.name, aspect: .wide)
        reloadBoard()
    }

    func clearBackground() {
        guard let repository, let boardID = selectedBoardID else { return }
        try? repository.setBackground(.defaultSolid, for: boardID)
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
