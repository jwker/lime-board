import Foundation

/// 诊断页要显示的一组只读字段。
///
/// 只放元数据，不放任何用户内容：看板名、卡片标题、评论都不进这里，也不进日志。
public nonisolated struct SyncDiagnostics: Equatable, Sendable {
    public var profile: SyncProfile
    public var containerIdentifier: String?
    /// CloudKit 环境。环境由 entitlements 写死，跟构建配置绑定，所以能直接报出来。
    public var environment: CloudKitEnvironment?
    public var databasePath: String
    public var databaseSize: Int64
    public var mediaPath: String
    public var mediaSize: Int64
    public var accountStatus: CloudAccountStatus
    public var recordedAccountID: String?
    public var accountFileURL: URL?
    /// 归属文件存在但读不出来。与「还没有归属记录」不同，不能当首次启动覆盖。
    public var accountOwnershipUnreadable: Bool = false
    /// 最新一份整库副本（旧格式）。只留作诊断与手工回滚，不是完整恢复来源。
    public var latestBackupPath: String?
    /// 最新一份完整本机备份的时间与种类。
    public var latestCompleteBackupAt: Date?
    public var latestCompleteBackupKind: LocalBackupKind?
    /// 最近一次创建本机备份失败的原因。
    public var backupFailureText: String?

    /// CloudKit 环境。`local` 不连云端，没有环境。
    public var environmentNote: String { environment?.displayText ?? "不连 CloudKit" }

    /// 数据库大小，人类可读。
    public var databaseSizeText: String { Self.format(databaseSize) }
    /// 图片目录大小，人类可读。
    public var mediaSizeText: String { Self.format(mediaSize) }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter.string(fromByteCount: bytes)
    }
}

/// 汇总诊断字段。路径、大小与归属都从磁盘读，账号状态由调用方传入。
public nonisolated enum SyncDiagnosticsBuilder {
    public static func make(
        profile: SyncProfile,
        accountStatus: CloudAccountStatus,
        in base: URL,
        fileManager: FileManager = .default
    ) -> SyncDiagnostics {
        let database = ModelContainerFactory.storeURL(for: profile, in: base)
        let media = ImageStore.root(for: profile, in: base)
        let ownershipState = AccountOwnershipStore.read(for: profile, in: base)
        return SyncDiagnostics(
            profile: profile,
            containerIdentifier: profile.containerIdentifier,
            environment: profile.environment,
            databasePath: database.path,
            databaseSize: databaseSize(at: database, fileManager: fileManager),
            mediaPath: media.path,
            mediaSize: directorySize(at: media, fileManager: fileManager),
            accountStatus: accountStatus,
            recordedAccountID: ownershipState.ownership?.userRecordID,
            accountFileURL: AccountOwnershipStore.fileURL(for: profile, in: base),
            accountOwnershipUnreadable: ownershipState == .unreadable,
            latestBackupPath: StoreBackups.copies(for: profile, in: base, fileManager: fileManager).last?.path
        )
    }

    public static func make(
        profile: SyncProfile,
        accountStatus: CloudAccountStatus,
        fileManager: FileManager = .default
    ) -> SyncDiagnostics {
        let base = (try? AppStorage.applicationSupport(fileManager: fileManager))
            ?? URL(filePath: NSTemporaryDirectory())
        return make(profile: profile, accountStatus: accountStatus, in: base, fileManager: fileManager)
    }

    /// 数据库由三个文件组成：主文件与 `-wal`、`-shm`。
    static func databaseSize(at url: URL, fileManager: FileManager) -> Int64 {
        ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let path = url.path + suffix
            guard let attributes = try? fileManager.attributesOfItem(atPath: path),
                  let size = attributes[.size] as? NSNumber else { return total }
            return total + size.int64Value
        }
    }

    /// 目录总大小，递归累加。目录不存在时返回 0。
    static func directorySize(at url: URL, fileManager: FileManager) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, let size = values?.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }
}
