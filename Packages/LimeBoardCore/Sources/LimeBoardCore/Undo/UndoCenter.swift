import Foundation

/// 一次可撤销的动作。只有两类：跨列拖拽与归档。
public nonisolated enum UndoAction: Equatable, Sendable {
    /// 跨列拖拽。`CardMove` 已经带原列与原位置。
    case move(CardMove)
    /// 归档。`name` 是对象的展示名，给提示条拼文案用。
    case archive(ObjectRef, name: String)
}

/// 撤销失败的原因。撤销不静默：失败时把原因带回给界面。
public nonisolated enum UndoFailure: Equatable, Sendable {
    /// 没有待撤销动作，或者动作已经过了生存期。
    case expired
    /// 拖拽的原列已归档，卡片放不回去。
    case sourceColumnArchived
    /// 拖拽的原列不存在。
    case sourceColumnMissing
    /// 归档的对象不存在。
    case objectMissing
    /// 存储层报错。
    case repositoryFailed(String)

    /// 界面直接显示的文案。
    public var message: String {
        switch self {
        case .expired: return "无法撤销：操作已过期"
        case .sourceColumnArchived: return "无法撤销：原列已归档"
        case .sourceColumnMissing: return "无法撤销：原列不存在"
        case .objectMissing: return "无法撤销：对象不存在"
        case .repositoryFailed(let reason): return "无法撤销：\(reason)"
        }
    }
}

/// 一次撤销的结果。
public nonisolated enum UndoOutcome: Equatable, Sendable {
    /// 动作已经撤销。
    case restored
    /// 撤销没有成功，原因在 `UndoFailure` 里。
    case failed(UndoFailure)
}

/// 撤销中心。只保留一个待撤销动作，负责它的生存期与恢复。
///
/// 计时从动作注册那一刻开始，不因悬停暂停。注册新动作会替换旧动作并重置计时；
/// 撤销之后立即清空。切页、进入后台时界面调用 `clear()` 作废当前的撤销入口。
///
/// 生存期与时间来源都可以注入，测试用固定时钟推进，不靠真实等待。
@MainActor
public final class UndoCenter {

    /// 默认生存期：5 秒。
    public static let defaultLifespan: TimeInterval = 5

    private let repository: BoardRepository
    private let clock: @Sendable () -> Date
    private let lifespan: TimeInterval
    private var action: UndoAction?
    private var expiresAt: Date?

    public init(
        repository: BoardRepository,
        clock: @escaping @Sendable () -> Date = { .now },
        lifespan: TimeInterval = UndoCenter.defaultLifespan
    ) {
        self.repository = repository
        self.clock = clock
        self.lifespan = lifespan
    }

    /// 当前可撤销的动作。过了生存期就是空。
    public var pending: UndoAction? {
        guard let action, !isExpired else { return nil }
        return action
    }

    /// 距离当前动作过期的剩余时间。没有待撤销动作时是 nil。
    ///
    /// 界面用它安排「动作过期后收起提示条」的计时，不用自己记一份生存期。
    public var remaining: TimeInterval? {
        guard action != nil, !isExpired, let expiresAt else { return nil }
        return max(0, expiresAt.timeIntervalSince(clock()))
    }

    /// 记住一个可撤销的动作，替换掉之前那个，并从头计时。
    public func register(_ action: UndoAction) {
        self.action = action
        expiresAt = clock().addingTimeInterval(lifespan)
    }

    /// 作废当前的撤销入口。提示条消失、切页、进入后台时调用。
    public func clear() {
        action = nil
        expiresAt = nil
    }

    /// 执行恢复。成功返回 `.restored`，失败返回原因，不静默。
    ///
    /// 成功后清空；失败时保留动作到原本的过期时间，不把失败当成已撤销。
    public func undo() -> UndoOutcome {
        guard let action, !isExpired else {
            clear()
            return .failed(.expired)
        }

        let outcome: UndoOutcome
        switch action {
        case .move(let move):
            outcome = undoMove(move)
        case .archive(let ref, _):
            outcome = undoArchive(ref)
        }
        if case .failed = outcome {
            // 失败不假装已撤销：动作留到原来的过期时间，提示条把原因留下。
        } else {
            clear()
        }
        return outcome
    }

    // MARK: - 恢复

    private func undoMove(_ move: CardMove) -> UndoOutcome {
        guard let sourceColumnID = move.sourceColumnID else {
            return .failed(.sourceColumnMissing)
        }
        do {
            guard let column = try repository.column(sourceColumnID) else {
                return .failed(.sourceColumnMissing)
            }
            // 仓储允许把卡片移进已归档的列，所以这里要自己挡住：放回归档列等于把卡片藏起来。
            guard column.archivedAt == nil else {
                return .failed(.sourceColumnArchived)
            }
            try repository.moveCard(move.cardID, to: sourceColumnID, at: move.sourceIndex)
            return .restored
        } catch {
            return .failed(failure(for: error))
        }
    }

    private func undoArchive(_ ref: ObjectRef) -> UndoOutcome {
        do {
            try repository.restore(ref)
            return .restored
        } catch {
            return .failed(failure(for: error))
        }
    }

    private func failure(for error: Error) -> UndoFailure {
        guard let repositoryError = error as? RepositoryError else {
            return .repositoryFailed(error.localizedDescription)
        }
        switch repositoryError {
        case .notFound:
            return .objectMissing
        case .emptyName:
            return .repositoryFailed("名称无效")
        case .limitReached:
            return .repositoryFailed("已达上限")
        case .saveFailed:
            return .repositoryFailed("保存失败，操作没有生效")
        }
    }

    private var isExpired: Bool {
        guard let expiresAt else { return true }
        return clock() >= expiresAt
    }
}
