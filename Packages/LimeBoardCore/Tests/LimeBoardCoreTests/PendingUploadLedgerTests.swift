import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

@Suite("待上传账本")
@MainActor
struct PendingUploadLedgerTests {
    /// 每个用例一个临时目录，互不干扰。
    func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-pending-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    @Test("同一个对象反复改，账本里只留一条，时间取最后那次")
    func recordMergesByIdentity() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: .developer, in: base))

        let cardID = UUID()
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.record([SyncChange(kind: .card, id: cardID, changedAt: earlier)])
        ledger.record([SyncChange(kind: .card, id: cardID, changedAt: earlier.addingTimeInterval(60))])

        #expect(ledger.count == 1)
        #expect(ledger.entries.first?.changedAt == earlier.addingTimeInterval(60))
    }

    @Test("不同类型可以共用同一个 UUID，账本按类型加 ID 区分")
    func identityIncludesKind() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: .developer, in: base))

        let id = UUID()
        ledger.record([
            SyncChange(kind: .card, id: id, changedAt: .now),
            SyncChange(kind: .comment, id: id, changedAt: .now)
        ])
        #expect(ledger.count == 2)
    }

    @Test("按导出起点结账：起点之前的不再计入，之后与同刻的保留")
    func pruneByCutoff() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: .developer, in: base))

        let cutoff = Date(timeIntervalSince1970: 1_800_000_000)
        let old = UUID()
        let equal = UUID()
        let newer = UUID()
        ledger.record([
            SyncChange(kind: .card, id: old, changedAt: cutoff.addingTimeInterval(-0.5)),
            SyncChange(kind: .card, id: equal, changedAt: cutoff),
            SyncChange(kind: .card, id: newer, changedAt: cutoff.addingTimeInterval(0.5))
        ])

        ledger.prune(uploadedBefore: cutoff)
        #expect(ledger.count == 2)
        #expect(!ledger.entries.contains { $0.id == old })
    }

    @Test("账本落盘后能读回来，时间精度不丢")
    func roundTripKeepsSubsecondPrecision() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = try #require(PendingUploadLedger.url(for: .developer, in: base))

        let changedAt = Date(timeIntervalSince1970: 1_800_000_000.375)
        let id = UUID()
        let ledger = PendingUploadLedger(url: url)
        ledger.record([SyncChange(kind: .card, id: id, changedAt: changedAt, isDeletion: true)])

        let reloaded = PendingUploadLedger(url: url)
        #expect(reloaded.count == 1)
        #expect(reloaded.entries.first?.id == id)
        #expect(reloaded.entries.first?.kind == .card)
        #expect(reloaded.entries.first?.isDeletion == true)
        // 截到整秒会让结账的先后判断反过来，所以这里必须精确。
        #expect(reloaded.entries.first?.changedAt == changedAt)
    }

    @Test("清空会连文件一起删掉")
    func clearRemovesFile() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = try #require(PendingUploadLedger.url(for: .developer, in: base))

        let ledger = PendingUploadLedger(url: url)
        ledger.record([SyncChange(kind: .space, id: UUID(), changedAt: .now)])
        #expect(FileManager.default.fileExists(atPath: url.path))

        ledger.clear()
        #expect(ledger.count == 0)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("local 配置没有账本文件，只在内存里记")
    func localHasNoFile() {
        #expect(SyncProfile.local.pendingFileName == nil)
        #expect(SyncProfile.developer.pendingFileName == "LimeBoard-pending-dev.json")
        #expect(SyncProfile.production.pendingFileName == "LimeBoard-pending.json")

        let ledger = PendingUploadLedger(url: PendingUploadLedger.url(for: .local, in: URL(filePath: "/tmp")))
        ledger.record([SyncChange(kind: .card, id: UUID(), changedAt: .now)])
        #expect(ledger.count == 1)
        #expect(ledger.url == nil)
    }

    @Test("账本文件坏了当空账本，不抛错")
    func corruptFileIsEmpty() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = try #require(PendingUploadLedger.url(for: .production, in: base))
        try Data("不是 JSON".utf8).write(to: url)

        #expect(PendingUploadLedger(url: url).count == 0)
    }
}

@Suite("仓储把改动交给账本")
@MainActor
struct RepositoryChangeTrackingTests {
    /// 记下每次保存交上来的改动。
    final class Recorder {
        var batches: [[SyncChange]] = []
    }

    func makeRepository() throws -> (SwiftDataBoardRepository, Recorder) {
        let recorder = Recorder()
        let repository = SwiftDataBoardRepository(
            container: try ModelContainerFactory.inMemory(),
            onWrite: { recorder.batches.append($0) }
        )
        return (repository, recorder)
    }

    @Test("新建空间会交给账本一条空间改动")
    func insertIsReported() throws {
        let (repository, recorder) = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")

        let changes = try #require(recorder.batches.last)
        #expect(changes.count == 1)
        #expect(changes.first?.kind == .space)
        #expect(changes.first?.id == spaceID)
        #expect(changes.first?.isDeletion == false)
    }

    @Test("改名字会交给账本一条改动")
    func updateIsReported() throws {
        let (repository, recorder) = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")
        recorder.batches.removeAll()

        try repository.renameSpace(spaceID, to: "私人")
        let changes = try #require(recorder.batches.last)
        #expect(changes.contains { $0.kind == .space && $0.id == spaceID && !$0.isDeletion })
    }

    @Test("没有改动就不交任何东西")
    func noChangeNoBatch() throws {
        let (repository, recorder) = try makeRepository()
        _ = try repository.createSpace(name: "工作")
        recorder.batches.removeAll()

        // 只读一次，不该产生保存。
        _ = try repository.spaceList()
        #expect(recorder.batches.isEmpty)
    }

    @Test("删掉评论按删除记，账本据此知道有一条删除要上传")
    func deleteIsReported() throws {
        let (repository, recorder) = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "待办", in: boardID)
        let cardID = try repository.createCard(title: "卡片", in: columnID)
        let commentID = try repository.addComment(to: cardID, body: "记录")
        recorder.batches.removeAll()

        try repository.deleteComment(commentID)
        let changes = try #require(recorder.batches.last)
        #expect(changes.contains { $0.kind == .comment && $0.id == commentID && $0.isDeletion })
    }

    @Test("事务提交只记一次账，事务失败一条都不记")
    func transactionAccounting() throws {
        let (repository, recorder) = try makeRepository()
        let existingSpaceID = try repository.createSpace(name: "原来")
        recorder.batches.removeAll()

        try repository.performTransaction {
            _ = try repository.createBoard(name: "事务看板", in: existingSpaceID, background: .defaultSolid)
            _ = try repository.createSpace(name: "事务空间")
        }
        #expect(recorder.batches.count == 1)
        let changes = try #require(recorder.batches.first)
        #expect(changes.contains { $0.kind == .board && !$0.isDeletion })
        #expect(changes.contains { $0.kind == .space && !$0.isDeletion })

        recorder.batches.removeAll()
        #expect(throws: RepositoryError.emptyName) {
            try repository.performTransaction {
                _ = try repository.createSpace(name: "半成品")
                _ = try repository.createSpace(name: "   ")
            }
        }
        #expect(recorder.batches.isEmpty)
        #expect(try repository.spaceList().map(\.name) == ["原来", "事务空间"])
    }

    @Test("清空本机数据会交上一整批删除")
    func eraseAllIsReported() throws {
        let (repository, recorder) = try makeRepository()
        _ = try repository.createSpace(name: "工作")
        recorder.batches.removeAll()

        try repository.eraseAll()
        let changes = try #require(recorder.batches.last)
        #expect(changes.contains { $0.kind == .space && $0.isDeletion })
    }

    @Test("待上传清单能按 id 取到对象现在的名字")
    func displayTitleLookup() throws {
        let (repository, _) = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")
        let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .defaultSolid)
        let columnID = try repository.createColumn(name: "待办", in: boardID)
        let cardID = try repository.createCard(title: "买牛奶", in: columnID)

        #expect(repository.syncDisplayTitle(for: .space, id: spaceID) == "工作")
        #expect(repository.syncDisplayTitle(for: .board, id: boardID) == "看板")
        #expect(repository.syncDisplayTitle(for: .column, id: columnID) == "待办")
        #expect(repository.syncDisplayTitle(for: .card, id: cardID) == "买牛奶")
        #expect(repository.syncDisplayTitle(for: .card, id: UUID()) == nil)
    }

    @Test("备份导出带上已归档的看板")
    func backupIncludesArchived() throws {
        let (repository, _) = try makeRepository()
        let spaceID = try repository.createSpace(name: "工作")
        _ = try repository.createBoard(name: "在用的", in: spaceID, background: .defaultSolid)
        let archivedID = try repository.createBoard(name: "收起来的", in: spaceID, background: .defaultSolid)
        try repository.archiveBoard(archivedID)

        let documents = try repository.backupDocuments(at: .now)
        #expect(documents.count == 2)
        #expect(documents.contains { $0.board.name == "收起来的" })
    }
}
