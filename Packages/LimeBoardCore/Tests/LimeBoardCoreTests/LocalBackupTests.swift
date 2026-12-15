import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

@Suite("本机备份与恢复")
struct LocalBackupTests {
    func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// 写一个真实可打开的 SwiftData 库到当前配置的位置。
    @MainActor
    func createRealStore(base: URL, profile: SyncProfile, spaces: [String]) throws {
        let url = ModelContainerFactory.storeURL(for: profile, in: base)
        let container = try ModelContainerFactory.persistent(at: url, cloudKitDatabase: .none)
        let repository = SwiftDataBoardRepository(container: container)
        for name in spaces {
            _ = try repository.createSpace(name: name)
        }
    }

    @MainActor
    func liveSpaceNames(base: URL, profile: SyncProfile) throws -> [String] {
        let url = ModelContainerFactory.storeURL(for: profile, in: base)
        let container = try ModelContainerFactory.persistent(at: url, cloudKitDatabase: .none)
        let context = ModelContext(container)
        let spaces = try context.fetch(FetchDescriptor<Space>())
        return spaces.map(\.name).sorted()
    }

    func writeMedia(base: URL, profile: SyncProfile, name: String, bytes: [UInt8]) throws -> URL {
        let covers = ImageStore.root(for: profile, in: base)
            .appending(path: "covers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        let url = covers.appending(path: name, directoryHint: .notDirectory)
        try Data(bytes).write(to: url)
        return url
    }

    func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    // MARK: - 创建与校验

    @Test("快照包含库、图片、归属、账本与清单；不完整目录不会出现在列表里")
    func completeManifestAndIncompleteHidden() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["旧数据"])
        let mediaURL = try writeMedia(base: base, profile: profile, name: "a.jpg", bytes: [1, 2, 3])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "_A"), for: profile, in: base)
        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: profile, in: base))
        ledger.record([SyncChange(kind: .card, id: UUID(), changedAt: .now)])

        let store = try LocalBackupStore(base: base)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let backup = try #require(try await store.createBackup(for: profile, kind: .daily, at: at))

        #expect(backup.hasStore)
        #expect(backup.hasMedia)
        #expect(backup.hasOwnership)
        #expect(backup.hasPendingLedger)
        #expect(backup.accountUserRecordID == "_A")
        #expect(backup.mediaFileCount == 1)
        #expect(backup.mediaBytes == Int64(3))
        #expect(backup.id.hasSuffix("-daily"))

        // 正常列表里有它。
        #expect(try await store.backups(for: profile).map(\.id) == [backup.id])

        // 清单在最后：留下一个只有数据没有清单的目录不应该被当成快照。
        let incomplete = try await store.backupsRoot(for: profile)
            .appending(path: "20200101-000000-daily", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: incomplete.appending(path: "manifest.json"))
        #expect(try await store.backups(for: profile).map(\.id) == [backup.id])

        // 删掉快照里的一个文件，清单与内容不再对得上，整份快照隐藏。
        let backupMedia = backup.directory.appending(path: "media/covers/a.jpg")
        try FileManager.default.removeItem(at: backupMedia)
        #expect(try await store.backups(for: profile).isEmpty)
        _ = mediaURL
    }

    @Test("没有数据库时 requireStore 直接跳过")
    func missingStoreSkipped() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try LocalBackupStore(base: base)

        let skipped = try await store.createBackup(for: .developer, kind: .daily, requireStore: true)
        #expect(skipped == nil)
        #expect(try await store.backups(for: .developer).isEmpty)
        let root = try await store.backupsRoot(for: .developer)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test("图片是独立副本：不共用 inode，原文件被改也不影响备份")
    func mediaIsIndependentCopy() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        let live = try writeMedia(base: base, profile: profile, name: "a.jpg", bytes: [1, 2, 3, 4, 5])
        let store = try LocalBackupStore(base: base)
        let backup = try #require(try await store.createBackup(for: profile, kind: .daily))

        let copied = backup.directory.appending(path: "media/covers/a.jpg")
        #expect(try Data(contentsOf: copied) == Data([1, 2, 3, 4, 5]))

        let liveInode = try #require(
            try FileManager.default.attributesOfItem(atPath: live.path)[.systemFileNumber] as? NSNumber
        )
        let copiedInode = try #require(
            try FileManager.default.attributesOfItem(atPath: copied.path)[.systemFileNumber] as? NSNumber
        )
        #expect(liveInode != copiedInode)

        // 原地覆盖原文件，备份内容保持不变。
        try Data([9, 9]).write(to: live, options: .atomic)
        #expect(try Data(contentsOf: copied) == Data([1, 2, 3, 4, 5]))
    }

    @Test("每种快照只留最近 3 份，新快照提交后才清理，受保护的旧份保留")
    func prunePerKindAndProtect() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.local
        try createRealStore(base: base, profile: profile, spaces: ["数据"])
        let store = try LocalBackupStore(base: base)
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        var ids: [String] = []
        for index in 0..<4 {
            let backup = try #require(try await store.createBackup(
                for: profile,
                kind: .daily,
                at: start.addingTimeInterval(TimeInterval(index))
            ))
            ids.append(backup.id)
        }
        // 保留最新 3 份，最旧那份被清掉。
        let kept = try await store.backups(for: profile).map(\.id)
        #expect(kept.count == 3)
        #expect(!kept.contains(ids[0]))
        #expect(kept.contains(ids[1]))
        #expect(kept.contains(ids[2]))
        #expect(kept.contains(ids[3]))

        // 另一种 kind 单独计数，不受每日备份清理影响。
        let switchBackup = try #require(try await store.createBackup(
            for: profile,
            kind: .beforeAccountSwitch,
            at: start.addingTimeInterval(10)
        ))
        #expect(try await store.backups(for: profile).filter { $0.kind == .daily }.count == 3)

        // 保护正在恢复的源快照（哪怕它最旧），清理时跳过它。
        let protectedID = kept[2]
        let extra = try #require(try await store.createBackup(
            for: profile,
            kind: .daily,
            at: start.addingTimeInterval(20),
            protectedIDs: [protectedID]
        ))
        #expect(extra.id != protectedID)
        let allDaily = try await store.backups(for: profile).filter { $0.kind == .daily }
        #expect(allDaily.count == 4)
        #expect(allDaily.contains { $0.id == protectedID })
        _ = switchBackup
    }

    @Test("云端备份按账号隔离：只列出当前账号的，无账号时一份也不给")
    func accountIsolation() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["数据"])
        let store = try LocalBackupStore(base: base)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let a = try #require(try await store.createBackup(for: profile, kind: .daily, accountUserRecordID: "A", at: at))
        let b = try #require(try await store.createBackup(for: profile, kind: .daily, accountUserRecordID: "B", at: at.addingTimeInterval(1)))

        #expect(try await store.backups(for: profile, matchingAccount: "A").map(\.id) == [a.id])
        #expect(try await store.backups(for: profile, matchingAccount: "B").map(\.id) == [b.id])
        #expect(try await store.backups(for: profile, matchingAccount: nil).isEmpty)

        // local 配置没有账号概念，列全部。
        try createRealStore(base: base, profile: .local, spaces: ["数据"])
        let local = try #require(try await store.createBackup(for: .local, kind: .daily, at: at))
        #expect(try await store.backups(for: .local, matchingAccount: nil).map(\.id) == [local.id])
    }

    // MARK: - 恢复

    @Test("恢复替换库、图片、归属与账本，保留恢复前备份，并清掉旧 WAL")
    func restoreRoundTrip() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["旧数据"])
        _ = try writeMedia(base: base, profile: profile, name: "old.jpg", bytes: [1, 2])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let ledgerURL = try #require(PendingUploadLedger.url(for: profile, in: base))
        PendingUploadLedger(url: ledgerURL).record([SyncChange(kind: .card, id: UUID(), changedAt: .now)])

        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(
            for: profile,
            kind: .daily,
            at: Date(timeIntervalSince1970: 1_800_000_000)
        ))

        // 改动当前数据：加空间、换图片、改账本。
        try createRealStore(base: base, profile: profile, spaces: ["新数据"])
        try writeMedia(base: base, profile: profile, name: "new.jpg", bytes: [9, 9, 9])
        PendingUploadLedger(url: ledgerURL).record([SyncChange(kind: .card, id: UUID(), changedAt: .now)])
        let liveStoreURL = ModelContainerFactory.storeURL(for: profile, in: base)
        try Data("stale-wal".utf8).write(to: URL(filePath: liveStoreURL.path + "-wal"))

        try await store.stageRestore(backupID: source.id, for: profile)
        let outcome = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .restored(let restoredID, let beforeRestoreID) = outcome else {
            Issue.record("恢复没有成功：\(outcome)")
            return
        }
        #expect(restoredID == source.id)
        #expect(beforeRestoreID != nil)

        #expect(try liveSpaceNames(base: base, profile: profile) == ["旧数据"])
        let liveMedia = ImageStore.root(for: profile, in: base).appending(path: "covers")
        let mediaNames = try FileManager.default.contentsOfDirectory(atPath: liveMedia.path)
        #expect(mediaNames == ["old.jpg"])
        #expect(try Data(contentsOf: liveMedia.appending(path: "old.jpg")) == Data([1, 2]))
        if case .found(let ownership) = AccountOwnershipStore.read(for: profile, in: base) {
            #expect(ownership.userRecordID == "A")
        } else {
            Issue.record("恢复后归属文件不见了")
        }
        #expect(PendingUploadLedger(url: ledgerURL).count == 1)

        // 旧 WAL 已经被删掉，没有盖到恢复后的主文件上。
        let walURL = URL(filePath: liveStoreURL.path + "-wal")
        if FileManager.default.fileExists(atPath: walURL.path) {
            #expect(try Data(contentsOf: walURL) != Data("stale-wal".utf8))
        }

        let backups = try await store.backups(for: profile)
        #expect(backups.contains { $0.kind == .beforeRestore && $0.id == beforeRestoreID })

        // 恢复出的归属文件仍是备份所属账号：启动时与当前账号比对会照常拦截。
        guard case .found(let restoredOwnership) = AccountOwnershipStore.read(for: profile, in: base) else {
            Issue.record("恢复后归属文件丢了")
            return
        }
        #expect(restoredOwnership.userRecordID == "A")
    }

    @Test("云配置缺归属文件的快照拒绝恢复，本机数据不动")
    func cloudBackupMissingOwnershipRefused() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["数据"])
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(for: profile, kind: .daily))
        #expect(!source.hasOwnership)
        #expect(source.accountUserRecordID == nil)

        try await store.stageRestore(backupID: source.id, for: profile)
        let outcome = await store.applyPendingRestore(for: profile, currentOwnership: .missing)
        #expect(outcome == .failed(message: LocalBackupError.cloudBackupMissingOwnership.localizedDescription, dataTouched: false))
        #expect(try liveSpaceNames(base: base, profile: profile) == ["数据"])
        #expect(try await store.backups(for: profile).filter { $0.kind == .beforeRestore }.isEmpty)
        #expect(try await store.pendingRestoreRequest(for: profile) == nil)
    }

    @Test("账号不匹配或归属读不出来时拒绝恢复")
    func accountMismatchAndUnreadableRefused() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["数据"])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(for: profile, kind: .daily))

        try await store.stageRestore(backupID: source.id, for: profile)
        let mismatch = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "B"))
        )
        #expect(mismatch == .failed(message: LocalBackupError.accountMismatch.localizedDescription, dataTouched: false))
        #expect(try await store.backups(for: profile).filter { $0.kind == .beforeRestore }.isEmpty)
        #expect(try liveSpaceNames(base: base, profile: profile) == ["数据"])

        try await store.stageRestore(backupID: source.id, for: profile)
        let unreadable = await store.applyPendingRestore(for: profile, currentOwnership: .unreadable)
        #expect(unreadable == .failed(message: LocalBackupError.ownershipUnreadable.localizedDescription, dataTouched: false))
        #expect(try await store.backups(for: profile).filter { $0.kind == .beforeRestore }.isEmpty)
    }

    @Test("恢复前备份失败时中止，本机数据不动")
    func beforeRestoreFailureAborts() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["数据"])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(for: profile, kind: .daily))
        let root = try await store.backupsRoot(for: profile)

        // 先写好阶段日志，再在恢复前备份的目标位置放一个同名文件，让创建备份失败。
        let blockedID = "19990101-000000-beforeRestore"
        try Data("占位".utf8).write(to: root.appending(path: blockedID))
        let journal = LocalRestoreJournal(
            schemaVersion: 1,
            profile: profile,
            backupID: source.id,
            beforeRestoreBackupID: blockedID,
            phase: .preparing,
            startedAt: .now
        )
        try writeJSON(journal, to: root.appending(path: LocalBackupStore.restoreJournalFileName))

        let outcome = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .failed(let message, let dataTouched) = outcome else {
            Issue.record("应该中止恢复：\(outcome)")
            return
        }
        #expect(!dataTouched)
        #expect(message.contains("恢复前备份"))
        #expect(try liveSpaceNames(base: base, profile: profile) == ["数据"])
        #expect(try await store.pendingRestoreRequest(for: profile) == nil)
        // 日志清掉，下次启动不会卡在坏快照上。
        #expect(!FileManager.default.fileExists(
            atPath: root.appending(path: LocalBackupStore.restoreJournalFileName).path
        ))
    }

    @Test("崩溃重入：日志阶段为 preparing 且恢复前备份已存在时不重复创建")
    func resumeDoesNotDuplicateBeforeRestore() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["备份里"])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(
            for: profile,
            kind: .daily,
            at: Date(timeIntervalSince1970: 1_800_000_000)
        ))
        let preexisting = try #require(try await store.createBackup(
            for: profile,
            kind: .beforeRestore,
            at: Date(timeIntervalSince1970: 1_800_000_001),
            id: "20270101-000000-beforeRestore"
        ))

        // 当前数据换了内容，模拟崩溃前已经做过恢复前备份。
        try createRealStore(base: base, profile: profile, spaces: ["当前"])
        let root = try await store.backupsRoot(for: profile)
        let journal = LocalRestoreJournal(
            schemaVersion: 1,
            profile: profile,
            backupID: source.id,
            beforeRestoreBackupID: preexisting.id,
            phase: .preparing,
            startedAt: .now
        )
        try writeJSON(journal, to: root.appending(path: LocalBackupStore.restoreJournalFileName))

        let outcome = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .restored(let restoredID, let beforeID) = outcome else {
            Issue.record("重入恢复失败：\(outcome)")
            return
        }
        #expect(restoredID == source.id)
        #expect(beforeID == preexisting.id)
        #expect(try liveSpaceNames(base: base, profile: profile) == ["备份里"])
        let beforeRestores = try await store.backups(for: profile).filter { $0.kind == .beforeRestore }
        #expect(beforeRestores.count == 1)
        #expect(beforeRestores.first?.id == preexisting.id)
    }

    @Test("替换中途失败保留日志；权限恢复后重试同一快照成功，不再多建恢复前备份")
    func replaceFailureResumes() async throws {
        let base = try makeBase()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.path)
            try? FileManager.default.removeItem(at: base)
        }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["备份里"])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(for: profile, kind: .daily))
        try createRealStore(base: base, profile: profile, spaces: ["当前"])
        try await store.stageRestore(backupID: source.id, for: profile)

        // 备份目录在子目录里还能写，但 base 目录不可写会让删除活库失败。
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: base.path)
        let first = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .failed(_, let dataTouched) = first else {
            Issue.record("第一次应该失败：\(first)")
            return
        }
        #expect(dataTouched)
        let root = try await store.backupsRoot(for: profile)
        #expect(FileManager.default.fileExists(
            atPath: root.appending(path: LocalBackupStore.restoreJournalFileName).path
        ))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.path)
        let second = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .restored(let restoredID, _) = second else {
            Issue.record("重试应该成功：\(second)")
            return
        }
        #expect(restoredID == source.id)
        #expect(try liveSpaceNames(base: base, profile: profile) == ["备份里"])
        let beforeRestores = try await store.backups(for: profile).filter { $0.kind == .beforeRestore }
        #expect(beforeRestores.count == 1)
        #expect(!FileManager.default.fileExists(
            atPath: root.appending(path: LocalBackupStore.restoreJournalFileName).path
        ))
    }

    @Test("数据库内容损坏的快照校验失败，不碰本机数据")
    func corruptStoreRefusedAtValidation() async throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let profile = SyncProfile.developer
        try createRealStore(base: base, profile: profile, spaces: ["备份里"])
        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "A"), for: profile, in: base)
        let store = try LocalBackupStore(base: base)
        let source = try #require(try await store.createBackup(for: profile, kind: .daily))
        try createRealStore(base: base, profile: profile, spaces: ["当前"])
        let liveBefore = try liveSpaceNames(base: base, profile: profile)

        // 改坏快照主库但保持字节数不变，清单校验仍通过，交给 staging 校验拦下。
        let backupStoreFile = source.directory
            .appending(path: "store", directoryHint: .isDirectory)
            .appending(path: profile.databaseFileName, directoryHint: .notDirectory)
        let size = try FileManager.default.attributesOfItem(atPath: backupStoreFile.path)[.size] as? NSNumber
        try Data(repeating: 0x41, count: size?.intValue ?? 4096).write(to: backupStoreFile)
        #expect(try await store.backup(id: source.id, for: profile) != nil)

        try await store.stageRestore(backupID: source.id, for: profile)
        let outcome = await store.applyPendingRestore(
            for: profile,
            currentOwnership: .found(AccountOwnership(userRecordID: "A"))
        )
        guard case .failed(_, let dataTouched) = outcome else {
            Issue.record("损坏的快照不应该能恢复：\(outcome)")
            return
        }
        #expect(!dataTouched)
        #expect(try liveSpaceNames(base: base, profile: profile) == liveBefore)
        #expect(try await store.backups(for: profile).filter { $0.kind == .beforeRestore }.isEmpty)
    }
}
