import CloudKit
import Foundation

/// CloudKit 账号状态。只用于诊断页与归属检查，不参与数据读写。
public nonisolated enum CloudAccountStatus: Equatable, Sendable {
    /// 已登录，可以用私有库。
    case available
    /// 没登录 iCloud。容器仍能打开，本机读写正常。
    case noAccount
    /// 账号受限，例如家长控制。
    case restricted
    /// 系统暂时不可用，稍后重试。
    case temporarilyUnavailable
    /// 取不到状态。
    case undetermined
    /// 读取失败，附带原因。
    case failed(String)
    /// `local` 配置，不连 CloudKit。
    case notConfigured
    /// 当前配置本该SYNC，但以 `.none` 打开（降级或验证用）。
    case disabled

    /// 诊断页显示的中文。
    public var displayText: String {
        switch self {
        case .available: "已连接 iCloud"
        case .noAccount: "未登录 iCloud"
        case .restricted: "账号受限"
        case .temporarilyUnavailable: "iCloud 暂时不可用"
        case .undetermined: "无法确定账号状态"
        case .failed(let reason): "读取失败：\(reason)"
        case .notConfigured: "仅保存在本机"
        case .disabled: "SYNC已停用（本机数据）"
        }
    }
}

/// 账号状态与用户记录 ID 的读取。
///
/// 单元测试不调用这两个方法：构造 `CKContainer` 会启动 CloudKit 的后台机制，
/// 与其它测试并行时会让测试宿主随机中止（见 `CloudKitSchemaTests` 的说明）。
public nonisolated enum CloudAccount {
    /// 账号状态。超过 `timeout` 没答就当「无法确定账号状态」。
    ///
    /// 必须带超时：容器答不上来时 `accountStatus()` 会一直挂着，而启动流程
    /// 在等它，结果是库都打不开——能不能看自己的数据，不该由 CloudKit 答不答话决定。
    public static func status(
        containerIdentifier: String,
        within timeout: Duration = .seconds(3)
    ) async -> CloudAccountStatus {
        await firstResult(within: timeout) { await rawStatus(containerIdentifier: containerIdentifier) }
            ?? .undetermined
    }

    private static func rawStatus(containerIdentifier: String) async -> CloudAccountStatus {
        let container = CKContainer(identifier: containerIdentifier)
        do {
            switch try await container.accountStatus() {
            case .available: return .available
            case .noAccount: return .noAccount
            case .restricted: return .restricted
            case .temporarilyUnavailable: return .temporarilyUnavailable
            case .couldNotDetermine: return .undetermined
            @unknown default: return .undetermined
            }
        } catch {
            return .failed(SyncErrorText.message(for: error))
        }
    }

    /// 当前登录账号的用户记录 ID。取不到或超时都返回 `nil`，不抛错——归属检查失败不该挡住启动。
    public static func currentUserRecordID(
        containerIdentifier: String,
        within timeout: Duration = .seconds(3)
    ) async -> String? {
        await firstResult(within: timeout) {
            let container = CKContainer(identifier: containerIdentifier)
            return try? await container.userRecordID().recordName
        } ?? nil
    }

    /// 取第一个回来的结果，超时给 `nil`。
    ///
    /// 不用 TaskGroup：它的作用域结束时会把子任务都等回来，而这里要防的恰好是
    /// 一个不理会取消、永远不返回的调用。慢的那个留在后台跑完就丢。
    nonisolated private static func firstResult<T: Sendable>(
        within timeout: Duration,
        _ work: @escaping @Sendable () async -> T
    ) async -> T? {
        let once = Once()
        return await withCheckedContinuation { continuation in
            Task {
                let value = await work()
                if once.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }
}

/// 只让一个结果生效。超时与真实结果总有一个先到，后到的那个丢掉。
private nonisolated final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    nonisolated func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}
