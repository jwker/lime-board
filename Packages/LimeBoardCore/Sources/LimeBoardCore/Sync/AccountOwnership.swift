import Foundation

/// 本机数据属于哪个 iCloud 账号。
///
/// 切换账号时系统可能清空本机库，清空与否不由应用控制，所以应用自己记一份归属。
/// 启动时与当前账号比对，不一致就提示，并在提示前导出一份 JSON 备份。
public nonisolated struct AccountOwnership: Codable, Equatable, Sendable {
    /// 上次SYNC时的用户记录 ID，由 `CKContainer.fetchUserRecordID` 取得。
    public var userRecordID: String
    /// 记录时间，排查时用。
    public var recordedAt: Date

    public init(userRecordID: String, recordedAt: Date = .now) {
        self.userRecordID = userRecordID
        self.recordedAt = recordedAt
    }
}

/// 归属文件的读取结果。缺失与损坏必须分开：缺失可以建立新基线，损坏说明
/// 曾经记过归属但读不出来，不能当成首次启动覆盖掉。
public nonisolated enum AccountOwnershipState: Equatable, Sendable {
    case found(AccountOwnership)
    case missing
    case unreadable

    public var ownership: AccountOwnership? {
        guard case let .found(ownership) = self else { return nil }
        return ownership
    }
}

/// 账号归属文件的读写。
///
/// 文件名随配置切，跟在数据库旁边。`local` 没有这个文件——它不连 CloudKit，
/// 写一个空归属只会制造歧义。
public nonisolated enum AccountOwnershipStore {
    public static func fileURL(for profile: SyncProfile, in base: URL) -> URL? {
        guard let name = profile.accountFileName else { return nil }
        return base.appending(path: name, directoryHint: .notDirectory)
    }

    public static func fileURL(for profile: SyncProfile, fileManager: FileManager = .default) throws -> URL? {
        guard profile.accountFileName != nil else { return nil }
        return fileURL(for: profile, in: try AppStorage.applicationSupport(fileManager: fileManager))
    }

    /// 读归属并区分「没有文件」与「文件在但读不出来」。
    public static func read(for profile: SyncProfile, in base: URL) -> AccountOwnershipState {
        guard let url = fileURL(for: profile, in: base) else { return .missing }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let ownership = try? decoder.decode(AccountOwnership.self, from: data) else {
            return .unreadable
        }
        return .found(ownership)
    }

    public static func read(for profile: SyncProfile, fileManager: FileManager = .default) -> AccountOwnershipState {
        guard let base = try? AppStorage.applicationSupport(fileManager: fileManager) else {
            return .missing
        }
        return read(for: profile, in: base)
    }

    /// 只看读得到的归属。需要区分缺失与损坏时用 `read`。
    public static func load(for profile: SyncProfile, in base: URL) -> AccountOwnership? {
        read(for: profile, in: base).ownership
    }

    public static func load(for profile: SyncProfile, fileManager: FileManager = .default) -> AccountOwnership? {
        read(for: profile, fileManager: fileManager).ownership
    }

    /// 写入归属。`local` 不写，直接返回。
    public static func save(
        _ ownership: AccountOwnership,
        for profile: SyncProfile,
        in base: URL
    ) throws {
        guard let url = fileURL(for: profile, in: base) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(ownership).write(to: url, options: .atomic)
    }

    public static func save(
        _ ownership: AccountOwnership,
        for profile: SyncProfile,
        fileManager: FileManager = .default
    ) throws {
        try save(ownership, for: profile, in: try AppStorage.applicationSupport(fileManager: fileManager))
    }
}
