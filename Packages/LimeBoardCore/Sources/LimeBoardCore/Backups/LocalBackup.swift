import Darwin
import Foundation
import SwiftData

/// 本机备份的种类。界面与清理策略按它区分。
public nonisolated enum LocalBackupKind: String, Codable, CaseIterable, Sendable {
    /// 每次启动前、容器打开之前留的一份。
    case daily
    /// 换 iCloud 账号、清掉旧账号数据之前留的一份。
    case beforeAccountSwitch
    /// 用户确认恢复另一份备份之前，给当前数据留的一份。
    case beforeRestore

    public var displayText: String {
        switch self {
        case .daily: "每日备份"
        case .beforeAccountSwitch: "换账号前备份"
        case .beforeRestore: "恢复前备份"
        }
    }
}

public nonisolated struct LocalBackupFile: Codable, Equatable, Sendable {
    public var name: String
    public var bytes: Int64

    public init(name: String, bytes: Int64) {
        self.name = name
        self.bytes = bytes
    }
}

/// 一份完整快照的清单。最后写入：目录里能读到合法清单，才算这份快照存在。
public nonisolated struct LocalBackupManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let currentLayoutVersion = 1

    public var schemaVersion: Int
    public var layoutVersion: Int
    public var kind: LocalBackupKind
    public var profile: SyncProfile
    public var createdAt: Date
    /// 这份数据属于哪个 iCloud 账号。`local` 配置没有账号，为 `nil`。
    public var accountUserRecordID: String?
    public var hasStore: Bool
    public var hasMedia: Bool
    public var hasOwnership: Bool
    public var hasPendingLedger: Bool
    public var storeFiles: [LocalBackupFile]
    public var mediaFileCount: Int
    public var mediaBytes: Int64

    public var storeBytes: Int64 {
        storeFiles.reduce(0) { $0 + $1.bytes }
    }

    public var totalBytes: Int64 { storeBytes + mediaBytes }
}

/// 界面列出的一份备份。只带元数据，不带内容。
public nonisolated struct LocalBackupInfo: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: LocalBackupKind
    public var profile: SyncProfile
    public var createdAt: Date
    public var accountUserRecordID: String?
    public var hasStore: Bool
    public var hasMedia: Bool
    public var hasOwnership: Bool
    public var hasPendingLedger: Bool
    public var storeBytes: Int64
    public var mediaFileCount: Int
    public var mediaBytes: Int64
    public var directory: URL

    public var totalBytes: Int64 { storeBytes + mediaBytes }

    public init(
        id: String,
        kind: LocalBackupKind,
        profile: SyncProfile,
        createdAt: Date,
        accountUserRecordID: String?,
        hasStore: Bool,
        hasMedia: Bool,
        hasOwnership: Bool,
        hasPendingLedger: Bool,
        storeBytes: Int64,
        mediaFileCount: Int,
        mediaBytes: Int64,
        directory: URL
    ) {
        self.id = id
        self.kind = kind
        self.profile = profile
        self.createdAt = createdAt
        self.accountUserRecordID = accountUserRecordID
        self.hasStore = hasStore
        self.hasMedia = hasMedia
        self.hasOwnership = hasOwnership
        self.hasPendingLedger = hasPendingLedger
        self.storeBytes = storeBytes
        self.mediaFileCount = mediaFileCount
        self.mediaBytes = mediaBytes
        self.directory = directory
    }
}

public nonisolated struct LocalRestoreRequest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var profile: SyncProfile
    public var backupID: String
    public var requestedAt: Date

    public init(
        profile: SyncProfile,
        backupID: String,
        requestedAt: Date = .now
    ) {
        schemaVersion = 1
        self.profile = profile
        self.backupID = backupID
        self.requestedAt = requestedAt
    }
}

/// 恢复进度日志。写入日志之后才开始改本机数据，下一次启动据此接着做完。
nonisolated struct LocalRestoreJournal: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        /// 已选中快照，正在（或已经）创建恢复前备份。
        case preparing
        /// 恢复前备份已就绪，开始替换本机数据。
        case applying
    }

    var schemaVersion: Int
    var profile: SyncProfile
    var backupID: String
    var beforeRestoreBackupID: String
    var phase: Phase
    var startedAt: Date
}

public nonisolated enum LocalRestoreOutcome: Equatable, Sendable {
    case none
    /// 恢复完成。`beforeRestoreBackupID` 是恢复前那份当前数据的快照。
    case restored(backupID: String, beforeRestoreBackupID: String?)
    /// 没恢复。`dataTouched` 为 `false` 表示本机现有数据还没动，可以照常打开。
    case failed(message: String, dataTouched: Bool)
}

public nonisolated enum LocalBackupError: Error, Equatable, LocalizedError {
    case invalidBackup(String)
    case profileMismatch
    case cloudBackupMissingOwnership
    case accountMismatch
    case ownershipUnreadable
    case copyFailed(String)
    case validationFailed(String)
    case beforeRestoreFailed(String)
    case alreadyExists

    public var errorDescription: String? {
        switch self {
        case let .invalidBackup(reason): "这份备份不完整，不能用来恢复：\(reason)"
        case .profileMismatch: "备份与当前数据配置不一致"
        case .cloudBackupMissingOwnership: "这份备份没有账号归属记录，不能恢复到云同步配置"
        case .accountMismatch: "这份备份属于另一个 iCloud 账号"
        case .ownershipUnreadable: "本机账号归属文件读不出来，无法确认备份属于当前账号"
        case let .copyFailed(reason): "复制文件失败：\(reason)"
        case let .validationFailed(reason): "备份无法通过数据库校验：\(reason)"
        case let .beforeRestoreFailed(reason): "恢复前备份当前数据失败，已中止恢复：\(reason)"
        case .alreadyExists: "同名备份已存在"
        }
    }
}

/// 本机备份的读写与启动期恢复。
///
/// 目录：`Application Support/LimeBoardBackups/<profile>/<UTC 时间戳>-<kind>/`。
/// 每个快照里有：`store/`、`media/`、`ownership.json`、`pending.json`、`manifest.json`。
/// 媒体文件按内容复制（优先 APFS clone，失败退回普通复制），绝不硬链接：硬链接
/// 与原文件共用 inode，一侧被原地截断或改权限另一侧也会跟着变。
///
/// 所有文件系统操作都在 actor 上执行，不占主线程。
public actor LocalBackupStore {
    public static let rootDirectoryName = "LimeBoardBackups"
    static let manifestFileName = "manifest.json"
    static let storeDirectoryName = "store"
    static let mediaDirectoryName = "media"
    static let ownershipFileName = "ownership.json"
    static let pendingFileName = "pending.json"
    static let restoreRequestFileName = "restore-request.json"
    static let restoreJournalFileName = "restore-journal.json"
    static let keepPerKind = 3

    public let base: URL
    private let fileManager: FileManager

    public init(base: URL? = nil, fileManager: FileManager = .default) throws {
        self.base = try base ?? AppStorage.applicationSupport(fileManager: fileManager)
        self.fileManager = fileManager
    }

    public static func backupsRoot(in base: URL) -> URL {
        base.appending(path: rootDirectoryName, directoryHint: .isDirectory)
    }

    public func backupsRoot(for profile: SyncProfile) -> URL {
        Self.backupsRoot(in: base).appending(path: profile.rawValue, directoryHint: .isDirectory)
    }

    public func backupsDirectory(for profile: SyncProfile, id: String) -> URL {
        backupsRoot(for: profile).appending(path: id, directoryHint: .isDirectory)
    }

    // MARK: - 创建快照

    /// 给当前本机数据创建一份完整快照。
    ///
    /// - Parameters:
    ///   - accountUserRecordID: 显式指定这份数据所属账号；不传就读归属文件。
    ///   - id: 指定目录名。恢复流程需要可重入的恢复前备份，用它做到崩溃后不重复创建。
    ///   - requireStore: 没有数据库主文件时是否报错。每日备份传 `false`，直接跳过。
    ///   - protectedIDs: 清理旧份时要保留的快照 ID（比如正在被恢复的源快照）。
    public func createBackup(
        for profile: SyncProfile,
        kind: LocalBackupKind,
        accountUserRecordID: String? = nil,
        at date: Date = .now,
        id preferredID: String? = nil,
        requireStore: Bool = false,
        protectedIDs: Set<String> = []
    ) throws -> LocalBackupInfo? {
        let storeURL = ModelContainerFactory.storeURL(for: profile, in: base)
        let hasStore = fileManager.fileExists(atPath: storeURL.path)
        if requireStore && !hasStore {
            return nil
        }

        let root = backupsRoot(for: profile)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let id = preferredID ?? uniqueBackupID(profile: profile, kind: kind, at: date)
        let finalDirectory = root.appending(path: id, directoryHint: .isDirectory)
        if fileManager.fileExists(atPath: finalDirectory.path) {
            throw LocalBackupError.alreadyExists
        }
        let tempDirectory = root.appending(
            path: ".incoming-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        var committed = false
        defer {
            if !committed {
                try? fileManager.removeItem(at: tempDirectory)
            }
        }

        // 数据库三个文件
        var storeFiles: [LocalBackupFile] = []
        if hasStore {
            let storeDirectory = tempDirectory.appending(path: Self.storeDirectoryName, directoryHint: .isDirectory)
            try fileManager.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let source = URL(filePath: storeURL.path + suffix)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                let name = profile.databaseFileName + suffix
                let destination = storeDirectory.appending(path: name, directoryHint: .notDirectory)
                try fileManager.copyItem(at: source, to: destination)
                let bytes = try fileSize(at: destination)
                storeFiles.append(LocalBackupFile(name: name, bytes: bytes))
            }
        }

        // 图片目录：独立副本，不是硬链接
        let sourceMedia = ImageStore.root(for: profile, in: base)
        let hasMedia = fileManager.fileExists(atPath: sourceMedia.path)
        var mediaFileCount = 0
        var mediaBytes: Int64 = 0
        if hasMedia {
            let destinationMedia = tempDirectory.appending(path: Self.mediaDirectoryName, directoryHint: .isDirectory)
            let copied = try copyDirectoryContents(from: sourceMedia, to: destinationMedia, clone: true)
            mediaFileCount = copied.files
            mediaBytes = copied.bytes
        }

        // 账号归属
        var hasOwnership = false
        let ownershipFile = AccountOwnershipStore.fileURL(for: profile, in: base)
        let ownershipState = AccountOwnershipStore.read(for: profile, in: base)
        var accountID = accountUserRecordID
        if accountID == nil {
            accountID = ownershipState.ownership?.userRecordID
        }
        if let ownershipFile, fileManager.fileExists(atPath: ownershipFile.path) {
            hasOwnership = true
            let destination = tempDirectory.appending(path: Self.ownershipFileName, directoryHint: .notDirectory)
            try fileManager.copyItem(at: ownershipFile, to: destination)
        }

        // 待上传账本
        var hasPendingLedger = false
        if let pendingURL = PendingUploadLedger.url(for: profile, in: base),
           fileManager.fileExists(atPath: pendingURL.path) {
            hasPendingLedger = true
            let destination = tempDirectory.appending(path: Self.pendingFileName, directoryHint: .notDirectory)
            try fileManager.copyItem(at: pendingURL, to: destination)
        }

        let manifest = LocalBackupManifest(
            schemaVersion: LocalBackupManifest.currentSchemaVersion,
            layoutVersion: LocalBackupManifest.currentLayoutVersion,
            kind: kind,
            profile: profile,
            createdAt: date,
            accountUserRecordID: accountID,
            hasStore: hasStore,
            hasMedia: hasMedia,
            hasOwnership: hasOwnership,
            hasPendingLedger: hasPendingLedger,
            storeFiles: storeFiles,
            mediaFileCount: mediaFileCount,
            mediaBytes: mediaBytes
        )
        // 清单最后写：中途失败留下的目录没有合法清单，不会被当成可恢复快照。
        let manifestData = try encodeManifest(manifest)
        try manifestData.write(
            to: tempDirectory.appending(path: Self.manifestFileName, directoryHint: .notDirectory),
            options: .atomic
        )
        try syncDirectoryTree(tempDirectory)
        try fileManager.moveItem(at: tempDirectory, to: finalDirectory)
        try syncDirectory(root)
        committed = true

        try prune(profile: profile, kind: kind, protecting: protectedIDs.union([id]))

        guard let info = loadInfo(id: id, for: profile) else {
            throw LocalBackupError.invalidBackup("刚写完的快照校验失败")
        }
        return info
    }

    // MARK: - 列出与校验

    /// 所有完整快照，按时间从新到旧。
    public func backups(for profile: SyncProfile) -> [LocalBackupInfo] {
        let root = backupsRoot(for: profile)
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        return names
            .filter { !$0.hasPrefix(".") }
            .compactMap { loadInfo(id: $0, for: profile) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 只列当前账号看得到、可恢复的快照。云配置下没有归属账号或账号不同的都不出现。
    public func backups(for profile: SyncProfile, matchingAccount accountUserRecordID: String?) -> [LocalBackupInfo] {
        backups(for: profile).filter { info in
            guard profile.containerIdentifier != nil else { return true }
            guard let accountUserRecordID, let backupAccount = info.accountUserRecordID else { return false }
            return backupAccount == accountUserRecordID
        }
    }

    public func backup(id: String, for profile: SyncProfile) -> LocalBackupInfo? {
        loadInfo(id: id, for: profile)
    }

    // MARK: - 恢复请求

    public func stageRestore(backupID: String, for profile: SyncProfile, at date: Date = .now) throws {
        guard loadInfo(id: backupID, for: profile) != nil else {
            throw LocalBackupError.invalidBackup("找不到这份备份")
        }
        let request = LocalRestoreRequest(profile: profile, backupID: backupID, requestedAt: date)
        try writeJSON(request, to: requestURL(for: profile))
    }

    public func pendingRestoreRequest(for profile: SyncProfile) -> LocalRestoreRequest? {
        guard let data = try? Data(contentsOf: requestURL(for: profile)),
              let request = try? decodeJSON(LocalRestoreRequest.self, from: data),
              request.profile == profile else { return nil }
        return request
    }

    public func clearRestoreRequest(for profile: SyncProfile) {
        try? fileManager.removeItem(at: requestURL(for: profile))
    }

    /// 清掉尚未执行的恢复请求与进度日志。只给 Debug 的 `-resetStore` 用。
    public func clearPendingRestoreState(for profile: SyncProfile) {
        clearRestoreRequest(for: profile)
        clearJournal(for: profile)
    }

    /// 启动期执行暂存的恢复请求。必须在本机容器打开、CloudKit 账号查询之前调用。
    ///
    /// 恢复不是原子替换：先写日志，再替换库、图片、归属与账本。中途崩溃下一次
    /// 启动看到日志会从同一份快照重来，不会重复创建恢复前备份。
    public func applyPendingRestore(
        for profile: SyncProfile,
        currentOwnership: AccountOwnershipState
    ) -> LocalRestoreOutcome {
        if let journal = readJournal(for: profile) {
            return continueRestore(journal, for: profile, currentOwnership: currentOwnership)
        }
        guard let request = pendingRestoreRequest(for: profile) else {
            return .none
        }
        guard request.schemaVersion == 1 else {
            clearRestoreRequest(for: profile)
            return .failed(message: "无法识别的恢复请求版本", dataTouched: false)
        }
        return beginRestore(backupID: request.backupID, for: profile, currentOwnership: currentOwnership)
    }

    // MARK: - 恢复实现

    private func beginRestore(
        backupID: String,
        for profile: SyncProfile,
        currentOwnership: AccountOwnershipState
    ) -> LocalRestoreOutcome {
        guard let manifest = validatedManifest(id: backupID, for: profile) else {
            clearRestoreRequest(for: profile)
            return .failed(message: LocalBackupError.invalidBackup("备份不存在或已损坏").errorDescription ?? "备份不可用", dataTouched: false)
        }
        do {
            try checkRestorable(manifest: manifest, profile: profile, currentOwnership: currentOwnership)
        } catch {
            clearRestoreRequest(for: profile)
            return .failed(message: error.localizedDescription, dataTouched: false)
        }

        let beforeRestoreID = uniqueBackupID(
            profile: profile,
            kind: .beforeRestore,
            at: .now,
            directory: backupsRoot(for: profile)
        )
        let journal = LocalRestoreJournal(
            schemaVersion: 1,
            profile: profile,
            backupID: backupID,
            beforeRestoreBackupID: beforeRestoreID,
            phase: .preparing,
            startedAt: .now
        )
        do {
            try writeJournal(journal, for: profile)
        } catch {
            return .failed(message: "无法写入恢复日志：\(error.localizedDescription)", dataTouched: false)
        }
        return continueRestore(journal, for: profile, currentOwnership: currentOwnership)
    }

    private func continueRestore(
        _ journal: LocalRestoreJournal,
        for profile: SyncProfile,
        currentOwnership: AccountOwnershipState
    ) -> LocalRestoreOutcome {
        guard journal.schemaVersion == 1, journal.profile == profile else {
            clearRestoreRequest(for: profile)
            clearJournal(for: profile)
            return .failed(message: "无法识别的恢复日志版本", dataTouched: false)
        }
        guard let manifest = validatedManifest(id: journal.backupID, for: profile) else {
            clearRestoreRequest(for: profile)
            clearJournal(for: profile)
            return .failed(message: "恢复源备份不存在或已损坏", dataTouched: false)
        }

        do {
            try checkRestorable(manifest: manifest, profile: profile, currentOwnership: currentOwnership)
        } catch {
            clearRestoreRequest(for: profile)
            clearJournal(for: profile)
            return .failed(message: error.localizedDescription, dataTouched: false)
        }

        // 1. 在 staging 里用当前 schema、CloudKit 关闭验证并迁移。
        // 先校验快照再创建恢复前备份：坏快照被拒时不会白白多出一份备份。
        let stagingRoot = backupsRoot(for: profile).appending(
            path: ".staging-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        defer { try? fileManager.removeItem(at: stagingRoot) }
        let stagedStore: URL
        do {
            stagedStore = try stageStore(fromBackup: journal.backupID, for: profile, into: stagingRoot)
            try validateStore(at: stagedStore)
        } catch {
            clearRestoreRequest(for: profile)
            clearJournal(for: profile)
            return .failed(message: LocalBackupError.validationFailed(error.localizedDescription).localizedDescription, dataTouched: false)
        }

        // 2. 恢复前备份：已存在就不重复创建（崩溃重入的幂等点）。
        var currentJournal = journal
        if currentJournal.phase == .preparing {
            let existing = loadInfo(id: currentJournal.beforeRestoreBackupID, for: profile)
            if existing == nil {
                do {
                    _ = try createBackup(
                        for: profile,
                        kind: .beforeRestore,
                        at: .now,
                        id: currentJournal.beforeRestoreBackupID,
                        protectedIDs: [currentJournal.backupID]
                    )
                } catch {
                    clearRestoreRequest(for: profile)
                    clearJournal(for: profile)
                    return .failed(
                        message: LocalBackupError.beforeRestoreFailed(error.localizedDescription).localizedDescription,
                        dataTouched: false
                    )
                }
            }
            currentJournal.phase = .applying
            do {
                try writeJournal(currentJournal, for: profile)
            } catch {
                return .failed(message: "无法更新恢复日志：\(error.localizedDescription)", dataTouched: false)
            }
        }

        // 3. 替换本机数据。失败时保留日志，下次启动重试同一份快照。
        do {
            try replaceLocalData(
                for: profile,
                backupID: journal.backupID,
                manifest: manifest,
                stagedStore: stagedStore
            )
            // 先清请求再清日志：任何一个时刻崩溃，重入都不会多建一份恢复前备份。
            clearRestoreRequest(for: profile)
            clearJournal(for: profile)
            return .restored(
                backupID: journal.backupID,
                beforeRestoreBackupID: journal.beforeRestoreBackupID
            )
        } catch {
            return .failed(message: "恢复中途失败：\(error.localizedDescription)。请重启应用重试。", dataTouched: true)
        }
    }

    private func checkRestorable(
        manifest: LocalBackupManifest,
        profile: SyncProfile,
        currentOwnership: AccountOwnershipState
    ) throws {
        guard manifest.profile == profile else {
            throw LocalBackupError.profileMismatch
        }
        guard profile.containerIdentifier != nil else { return }
        guard manifest.hasOwnership, let backupAccount = manifest.accountUserRecordID else {
            throw LocalBackupError.cloudBackupMissingOwnership
        }
        switch currentOwnership {
        case .missing:
            // 当前没有归属记录（例如首次启动还没建立基线）：允许恢复，恢复后
            // 归属文件会按快照恢复，随后照常与当前 iCloud 账号比对。
            return
        case .unreadable:
            throw LocalBackupError.ownershipUnreadable
        case .found(let ownership):
            guard ownership.userRecordID == backupAccount else {
                throw LocalBackupError.accountMismatch
            }
        }
    }

    private func stageStore(fromBackup backupID: String, for profile: SyncProfile, into stagingRoot: URL) throws -> URL {
        let backupDirectory = backupsDirectory(for: profile, id: backupID)
        let sourceDirectory = backupDirectory.appending(path: Self.storeDirectoryName, directoryHint: .isDirectory)
        let destinationDirectory = stagingRoot.appending(path: Self.storeDirectoryName, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let name = profile.databaseFileName + suffix
            let source = sourceDirectory.appending(path: name, directoryHint: .notDirectory)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let destination = destinationDirectory.appending(path: name, directoryHint: .notDirectory)
            try fileManager.copyItem(at: source, to: destination)
        }
        return destinationDirectory.appending(path: profile.databaseFileName, directoryHint: .notDirectory)
    }

    private func validateStore(at storeURL: URL) throws {
        guard fileManager.fileExists(atPath: storeURL.path) else {
            throw LocalBackupError.validationFailed("备份里没有数据库文件")
        }
        // SwiftData 打开损坏的 SQLite 时可能「恢复」成一个空库，光看打开成功会把
        // 内容已经坏掉的快照当成合法快照。先核对 SQLite 文件头。
        let header = try FileHandle(forReadingFrom: storeURL).read(upToCount: 16) ?? Data()
        guard header == Data("SQLite format 3\0".utf8) else {
            throw LocalBackupError.validationFailed("数据库文件头不正确")
        }
        let container = try ModelContainerFactory.persistent(at: storeURL, cloudKitDatabase: .none)
        let context = ModelContext(container)
        _ = try context.fetch(FetchDescriptor<Space>())
        _ = try context.fetch(FetchDescriptor<Board>())
        _ = try context.fetch(FetchDescriptor<Card>())
    }

    private func replaceLocalData(
        for profile: SyncProfile,
        backupID: String,
        manifest: LocalBackupManifest,
        stagedStore: URL
    ) throws {
        let backupDirectory = backupsDirectory(for: profile, id: backupID)
        let liveStore = ModelContainerFactory.storeURL(for: profile, in: base)

        // 库：先删掉当前三个后缀，免得旧的 -wal 盖到恢复后的主文件上。
        for suffix in ["", "-wal", "-shm"] {
            let live = URL(filePath: liveStore.path + suffix)
            if fileManager.fileExists(atPath: live.path) {
                try fileManager.removeItem(at: live)
            }
        }
        for suffix in ["", "-wal", "-shm"] {
            let staged = URL(filePath: stagedStore.path + suffix)
            guard fileManager.fileExists(atPath: staged.path) else { continue }
            try fileManager.copyItem(at: staged, to: URL(filePath: liveStore.path + suffix))
        }

        // 图片：整目录替换；快照里没有就替换为没有。
        let liveMedia = ImageStore.root(for: profile, in: base)
        if fileManager.fileExists(atPath: liveMedia.path) {
            try fileManager.removeItem(at: liveMedia)
        }
        if manifest.hasMedia {
            let sourceMedia = backupDirectory.appending(path: Self.mediaDirectoryName, directoryHint: .isDirectory)
            _ = try copyDirectoryContents(from: sourceMedia, to: liveMedia, clone: true)
        }

        // 归属
        if let ownershipURL = AccountOwnershipStore.fileURL(for: profile, in: base) {
            if manifest.hasOwnership {
                let source = backupDirectory.appending(path: Self.ownershipFileName, directoryHint: .notDirectory)
                try? fileManager.removeItem(at: ownershipURL)
                try fileManager.copyItem(at: source, to: ownershipURL)
            } else if fileManager.fileExists(atPath: ownershipURL.path) {
                try fileManager.removeItem(at: ownershipURL)
            }
        }

        // 待上传账本
        if let pendingURL = PendingUploadLedger.url(for: profile, in: base) {
            if manifest.hasPendingLedger {
                let source = backupDirectory.appending(path: Self.pendingFileName, directoryHint: .notDirectory)
                try? fileManager.removeItem(at: pendingURL)
                try fileManager.copyItem(at: source, to: pendingURL)
            } else if fileManager.fileExists(atPath: pendingURL.path) {
                try fileManager.removeItem(at: pendingURL)
            }
        }

        try syncDirectory(liveStore.deletingLastPathComponent())
    }

    // MARK: - 校验与清理

    private func validatedManifest(id: String, for profile: SyncProfile) -> LocalBackupManifest? {
        guard let info = loadInfo(id: id, for: profile) else { return nil }
        guard let data = try? Data(contentsOf: info.directory.appending(path: Self.manifestFileName)),
              let manifest = try? decodeJSON(LocalBackupManifest.self, from: data) else { return nil }
        return manifest
    }

    private func loadInfo(id: String, for profile: SyncProfile) -> LocalBackupInfo? {
        let directory = backupsDirectory(for: profile, id: id)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        let manifestURL = directory.appending(path: Self.manifestFileName, directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? decodeJSON(LocalBackupManifest.self, from: data) else { return nil }
        guard manifest.schemaVersion == LocalBackupManifest.currentSchemaVersion,
              manifest.layoutVersion == LocalBackupManifest.currentLayoutVersion,
              manifest.profile == profile,
              id.hasSuffix("-\(manifest.kind.rawValue)") else { return nil }

        // 库文件必须与清单一一对应
        let storeDirectory = directory.appending(path: Self.storeDirectoryName, directoryHint: .isDirectory)
        if manifest.hasStore {
            guard !manifest.storeFiles.isEmpty else { return nil }
        } else {
            guard manifest.storeFiles.isEmpty else { return nil }
        }
        for file in manifest.storeFiles {
            let url = storeDirectory.appending(path: file.name, directoryHint: .notDirectory)
            guard let size = try? fileSize(at: url), size == file.bytes else { return nil }
        }
        let primary = storeDirectory.appending(path: profile.databaseFileName, directoryHint: .notDirectory)
        if manifest.hasStore && !fileManager.fileExists(atPath: primary.path) { return nil }

        // 图片目录内容与清单一致
        let mediaDirectory = directory.appending(path: Self.mediaDirectoryName, directoryHint: .isDirectory)
        if manifest.hasMedia {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: mediaDirectory.path, isDirectory: &isDir),
                  isDir.boolValue else { return nil }
            guard let counts = try? directoryCounts(mediaDirectory),
                  counts.files == manifest.mediaFileCount,
                  counts.bytes == manifest.mediaBytes else { return nil }
        } else if fileManager.fileExists(atPath: mediaDirectory.path) {
            return nil
        }

        if manifest.hasOwnership {
            let ownership = directory.appending(path: Self.ownershipFileName, directoryHint: .notDirectory)
            guard fileManager.fileExists(atPath: ownership.path) else { return nil }
        }
        if manifest.hasPendingLedger {
            let pending = directory.appending(path: Self.pendingFileName, directoryHint: .notDirectory)
            guard fileManager.fileExists(atPath: pending.path) else { return nil }
        }

        return LocalBackupInfo(
            id: id,
            kind: manifest.kind,
            profile: manifest.profile,
            createdAt: manifest.createdAt,
            accountUserRecordID: manifest.accountUserRecordID,
            hasStore: manifest.hasStore,
            hasMedia: manifest.hasMedia,
            hasOwnership: manifest.hasOwnership,
            hasPendingLedger: manifest.hasPendingLedger,
            storeBytes: manifest.storeBytes,
            mediaFileCount: manifest.mediaFileCount,
            mediaBytes: manifest.mediaBytes,
            directory: directory
        )
    }

    /// 每种快照只留最近 `keepPerKind` 份，且在提交新快照之后才清理。
    private func prune(profile: SyncProfile, kind: LocalBackupKind, protecting: Set<String>) throws {
        let all = backups(for: profile)
            .filter { $0.kind == kind }
            .sorted { $0.createdAt > $1.createdAt }
        let keep = all.filter { protecting.contains($0.id) || all.firstIndex(of: $0)! < Self.keepPerKind }
        let keepIDs = Set(keep.map(\.id))
        for info in all where !keepIDs.contains(info.id) {
            try? fileManager.removeItem(at: info.directory)
        }
    }

    // MARK: - 小工具

    private func uniqueBackupID(
        profile: SyncProfile,
        kind: LocalBackupKind,
        at date: Date,
        directory: URL? = nil
    ) -> String {
        let root = directory ?? backupsRoot(for: profile)
        let stamp = backupStamp(date)
        let base = "\(stamp)-\(kind.rawValue)"
        var candidate = base
        var index = 2
        while fileManager.fileExists(atPath: root.appending(path: candidate).path) {
            candidate = "\(stamp)-\(index)-\(kind.rawValue)"
            index += 1
        }
        return candidate
    }

    private func backupStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private func requestURL(for profile: SyncProfile) -> URL {
        backupsRoot(for: profile).appending(path: Self.restoreRequestFileName, directoryHint: .notDirectory)
    }

    private func journalURL(for profile: SyncProfile) -> URL {
        backupsRoot(for: profile).appending(path: Self.restoreJournalFileName, directoryHint: .notDirectory)
    }

    private func readJournal(for profile: SyncProfile) -> LocalRestoreJournal? {
        guard let data = try? Data(contentsOf: journalURL(for: profile)),
              let journal = try? decodeJSON(LocalRestoreJournal.self, from: data) else { return nil }
        return journal
    }

    private func writeJournal(_ journal: LocalRestoreJournal, for profile: SyncProfile) throws {
        try writeJSON(journal, to: journalURL(for: profile))
    }

    private func clearJournal(for profile: SyncProfile) {
        try? fileManager.removeItem(at: journalURL(for: profile))
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        try syncFile(url)
    }

    private func encodeManifest(_ manifest: LocalBackupManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(manifest)
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    private func fileSize(at url: URL) throws -> Int64 {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func directoryCounts(_ root: URL) throws -> (files: Int, bytes: Int64) {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return (0, 0) }
        var files = 0
        var bytes: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { continue }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
        }
        return (files, bytes)
    }

    /// 递归复制目录内容。`clone` 为真时优先 APFS clone（独立 inode，共享数据块），
    /// 失败退回普通复制。
    private func copyDirectoryContents(
        from source: URL,
        to destination: URL,
        clone: Bool
    ) throws -> (files: Int, bytes: Int64) {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let sourcePath = source.standardizedFileURL.path
        guard let enumerator = fileManager.enumerator(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return (0, 0) }
        var files = 0
        var bytes: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            let relative: String
            if url.standardizedFileURL.path.hasPrefix(sourcePath + "/") {
                relative = String(url.standardizedFileURL.path.dropFirst(sourcePath.count + 1))
            } else {
                relative = url.lastPathComponent
            }
            let target = destination.appending(path: relative)
            if values.isDirectory == true {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard values.isRegularFile == true else { continue }
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? fileManager.removeItem(at: target)
            if clone {
                try copyFileCloningIfPossible(from: url, to: target)
            } else {
                try fileManager.copyItem(at: url, to: target)
            }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
        }
        return (files, bytes)
    }

    private func copyFileCloningIfPossible(from source: URL, to destination: URL) throws {
        let cloneFlags = copyfile_flags_t(COPYFILE_CLONE | COPYFILE_ALL)
        let copied = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                copyfile(sourcePath, destinationPath, nil, cloneFlags)
            }
        }
        if copied == 0 { return }
        try? fileManager.removeItem(at: destination)
        let copyFlags = copyfile_flags_t(COPYFILE_ALL)
        let fallback = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                copyfile(sourcePath, destinationPath, nil, copyFlags)
            }
        }
        guard fallback == 0 else {
            throw LocalBackupError.copyFailed("\(source.lastPathComponent)（\(String(cString: strerror(errno)))）")
        }
    }

    private func syncDirectoryTree(_ root: URL) throws {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey]
        ) else { return }
        var directories: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values.isDirectory == true {
                directories.append(url)
            } else if values.isRegularFile == true {
                try syncFile(url)
            }
        }
        for directory in directories.sorted(by: { $0.path.count > $1.path.count }) {
            try syncDirectory(directory)
        }
        try syncDirectory(root)
    }

    private func syncFile(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else {
            throw LocalBackupError.copyFailed("无法同步 \(url.lastPathComponent)")
        }
        defer { close(fd) }
        guard fsync(fd) == 0 else {
            throw LocalBackupError.copyFailed("无法同步 \(url.lastPathComponent)")
        }
    }

    private func syncDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = fsync(fd)
    }
}
