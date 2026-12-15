import Foundation
import Testing
@testable import LimeBoardCore

@Suite("账号归属与诊断")
struct SyncOwnershipTests {
    /// 每个用例一个临时目录，互不干扰。
    func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    @Test("账号归属文件名按配置切，local 没有")
    func accountFileNames() {
        #expect(SyncProfile.production.accountFileName == "LimeBoard-account.json")
        #expect(SyncProfile.developer.accountFileName == "LimeBoard-account-dev.json")
        #expect(SyncProfile.local.accountFileName == nil)

        let base = URL(filePath: "/tmp/limeboard", directoryHint: .isDirectory)
        #expect(AccountOwnershipStore.fileURL(for: .local, in: base) == nil)
        #expect(AccountOwnershipStore.fileURL(for: .developer, in: base)?.lastPathComponent == "LimeBoard-account-dev.json")
    }

    @Test("归属写到磁盘后能读回来")
    func ownershipRoundTrip() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let ownership = AccountOwnership(
            userRecordID: "_abc123",
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        try AccountOwnershipStore.save(ownership, for: .developer, in: base)

        let loaded = try #require(AccountOwnershipStore.load(for: .developer, in: base))
        #expect(loaded.userRecordID == "_abc123")
        #expect(abs(loaded.recordedAt.timeIntervalSince1970 - 1_800_000_000) < 1)
    }

    @Test("local 配置不写归属文件")
    func localWritesNothing() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "_abc"), for: .local, in: base)

        let contents = try FileManager.default.contentsOfDirectory(atPath: base.path)
        #expect(contents.isEmpty)
        #expect(AccountOwnershipStore.load(for: .local, in: base) == nil)
    }

    @Test("归属文件缺失或损坏时不报错")
    func missingOwnershipReturnsNil() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        #expect(AccountOwnershipStore.load(for: .production, in: base) == nil)

        let url = try #require(AccountOwnershipStore.fileURL(for: .production, in: base))
        try Data("不是 JSON".utf8).write(to: url)
        #expect(AccountOwnershipStore.load(for: .production, in: base) == nil)
    }

    @Test("读取区分缺失与损坏；损坏时文件保持原样不覆盖")
    func readDistinguishesMissingAndUnreadable() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        #expect(AccountOwnershipStore.read(for: .production, in: base) == .missing)

        let url = try #require(AccountOwnershipStore.fileURL(for: .production, in: base))
        let garbage = Data("不是 JSON".utf8)
        try garbage.write(to: url)
        #expect(AccountOwnershipStore.read(for: .production, in: base) == .unreadable)
        #expect(try Data(contentsOf: url) == garbage)

        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "_abc"), for: .production, in: base)
        let state = AccountOwnershipStore.read(for: .production, in: base)
        guard case .found(let ownership) = state else {
            Issue.record("应该是找到：\(state)")
            return
        }
        #expect(ownership.userRecordID == "_abc")
    }

    @Test("诊断字段：数据库三个文件都计入大小，图片目录递归求和")
    func diagnosticsSizes() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let database = ModelContainerFactory.storeURL(for: .developer, in: base)
        for (suffix, size) in [("", 100), ("-wal", 30), ("-shm", 2)] {
            try Data(repeating: 0, count: size).write(to: URL(filePath: database.path + suffix))
        }
        let media = ImageStore.root(for: .developer, in: base)
        let covers = media.appending(path: "covers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 50).write(to: covers.appending(path: "a.jpg"))
        try Data(repeating: 0, count: 25).write(to: media.appending(path: "b.jpg"))

        let diagnostics = SyncDiagnosticsBuilder.make(profile: .developer, accountStatus: .noAccount, in: base)

        #expect(diagnostics.databaseSize == 132)
        #expect(diagnostics.mediaSize == 75)
        #expect(diagnostics.profile == .developer)
        #expect(diagnostics.containerIdentifier == SyncProfile.productionContainerIdentifier)
        #expect(diagnostics.accountStatus == .noAccount)
        #expect(diagnostics.databasePath == database.path)
        #expect(diagnostics.mediaPath == media.path)
        #expect(diagnostics.environmentNote == "开发环境")
    }

    @Test("诊断字段：没有记录的账号时归属为空")
    func diagnosticsOwnership() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let empty = SyncDiagnosticsBuilder.make(profile: .production, accountStatus: .available, in: base)
        #expect(empty.recordedAccountID == nil)
        #expect(empty.accountFileURL?.lastPathComponent == "LimeBoard-account.json")

        try AccountOwnershipStore.save(AccountOwnership(userRecordID: "_xyz"), for: .production, in: base)
        let recorded = SyncDiagnosticsBuilder.make(profile: .production, accountStatus: .available, in: base)
        #expect(recorded.recordedAccountID == "_xyz")
    }

    @Test("local 的诊断状态是「仅保存在本机」")
    func localStatusText() {
        let base = URL(filePath: "/tmp/limeboard", directoryHint: .isDirectory)
        let diagnostics = SyncDiagnosticsBuilder.make(profile: .local, accountStatus: .notConfigured, in: base)
        #expect(diagnostics.containerIdentifier == nil)
        #expect(diagnostics.accountStatus.displayText == "仅保存在本机")
        #expect(diagnostics.accountFileURL == nil)
    }

    @Test("备份文件名用 UTC 时间戳，同名时依次避让")
    func backupFileNameAndAvoidance() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SyncBackup.fileName(at: date) == "LimeBoard-backup-20270115-080000.json")

        let document = BoardExportDocument(
            schemaVersion: BoardExporter.schemaVersion,
            exportedAt: date,
            board: ExportBoard(
                name: "工作",
                background: ExportBackground(kind: "solid", colorHex: "#123456", gradientID: nil, imageName: nil),
                isStarred: false,
                lastOpenedAt: nil,
                labels: [],
                columns: []
            )
        )

        let first = try SyncBackup.write([document], to: base, at: date)
        #expect(first.lastPathComponent == "LimeBoard-backup-20270115-080000.json")

        let second = try SyncBackup.write([document], to: base, at: date)
        #expect(second.lastPathComponent == "LimeBoard-backup-20270115-080000-2.json")

        let data = try Data(contentsOf: second)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SyncBackupDocument.self, from: data)
        #expect(decoded.boards.count == 1)
        #expect(decoded.boards.first?.board.name == "工作")
        #expect(decoded.schemaVersion == 1)
    }
}

@Suite("账号切换前的备份")
struct SyncBackupExportTests {
    @Test("把所有看板收集成一份备份文档")
    @MainActor
    func collectsAllBoards() throws {
        let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
        let spaceID = try repository.createSpace(name: "工作")
        let boardID = try repository.createBoard(name: "产品看板", in: spaceID, background: .solid("#123456"))
        let columnID = try repository.createColumn(name: "要做", in: boardID)
        _ = try repository.createCard(title: "第一张", in: columnID)

        let documents = try SyncBackup.exportAllBoards(from: repository)

        #expect(documents.count == 1)
        #expect(documents.first?.board.name == "产品看板")
        #expect(documents.first?.board.columns.first?.cards.map(\.title) == ["第一张"])
    }

    @Test("没有看板时返回空数组")
    @MainActor
    func emptyRepository() throws {
        let repository = SwiftDataBoardRepository(container: try ModelContainerFactory.inMemory())
        #expect(try SyncBackup.exportAllBoards(from: repository).isEmpty)
    }
}
