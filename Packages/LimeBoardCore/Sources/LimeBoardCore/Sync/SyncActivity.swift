import Foundation
import Observation
import SwiftData

/// SYNC活动信号：把 SwiftData 的 `HistoryObserver` 包装成一个可观察的计数器。
///
/// 界面在 `onChange` 里订阅 `generation`，变化时重读自己的数据。信号只负责
/// 「有变化」这件事，重读什么、什么时候重读由各界面决定（见设计文档 8.3）。
///
/// 不过滤作者：本机写入也会让计数加一，界面写完自己就会重读一遍。这是设计文档
/// 8.3 允许的退路——`HistoryObserver` 的 `authors` 参数实测并不能排除本机事务
/// （在 iOS 27 上，把导入作者传进去之后本机写入仍然计数），所以不用它。
///
/// 导入事务的作者标识实测是 `NSCloudKitMirroringDelegate.import`，留在这里备查。
/// 重读的副作用（例如正在输入时被冲掉）由各界面自己的草稿规则兜住，见 P3 第 3 张XX。
@MainActor
@Observable
public final class SyncActivity {
    public let container: ModelContainer

    private let observer: HistoryObserver?

    /// 单调递增。读它会建立观察依赖，界面因此能自动重绘。
    public var generation: Int {
        observer?.eventCounter ?? 0
    }

    /// CloudKit 导入事务的作者标识。实测值，换系统版本时用 `-dumpHistoryAuthors` 重测。
    public static let cloudKitImportAuthor = "NSCloudKitMirroringDelegate.import"

    public init(container: ModelContainer, authors: Set<String> = []) {
        self.container = container
        self.observer = try? HistoryObserver(
            observedModels: Self.observedModels,
            authors: authors,
            modelContainer: container
        )
    }

    /// 八个实体。信号只关心它们，其它表的变化与界面无关。
    public static let observedModels: [any PersistentModel.Type] = [
        Space.self,
        Board.self,
        BoardColumn.self,
        Card.self,
        Label.self,
        Checklist.self,
        ChecklistItem.self,
        Comment.self
    ]

    /// 最近若干条历史事务的作者。用来确认 CloudKit 导入用的标识是什么。
    ///
    /// 作者为 `nil` 表示这次事务没写作者（本机写入通常如此）。
    public func recentAuthors(limit: Int = 20) -> [String] {
        let descriptor = HistoryDescriptor<DefaultHistoryTransaction>()
        guard let transactions = try? container.mainContext.fetchHistory(descriptor) else { return [] }
        let authors = transactions.suffix(limit).map { $0.author ?? "(nil)" }
        var seen = Set<String>()
        return authors.filter { seen.insert($0).inserted }
    }
}
