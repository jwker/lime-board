import CloudKit
import Foundation
import Testing
@testable import LimeBoardCore

@Suite("图片同步")
struct MediaSyncTests {

    @Test("待传集合是「被引用的」减去「已上传的」")
    func pendingSet() {
        let media = [
            ReferencedMedia(name: "a", folder: .covers),
            ReferencedMedia(name: "b", folder: .backgrounds),
            ReferencedMedia(name: "c", folder: .covers)
        ]
        let pending = MediaUploadQueue.pending(media: media, uploaded: ["b"])
        #expect(pending.map(\.name) == ["a", "c"])
    }

    @Test("同一张图既是封面又是背景时只留一条")
    func deduplicatesSameName() {
        let media = [
            ReferencedMedia(name: "a", folder: .covers),
            ReferencedMedia(name: "a", folder: .backgrounds)
        ]
        let pending = MediaUploadQueue.pending(media: media, uploaded: [])
        #expect(pending.count == 1)
    }

    @Test("已上传名单能写能读能清空")
    func ledgerRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "media-ledger-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = MediaUploadLedger(url: root.appending(path: "uploaded-media.json"))

        #expect(ledger.load().isEmpty)

        try ledger.save(["a", "b"])
        #expect(ledger.load() == ["a", "b"])

        ledger.clear()
        #expect(ledger.load().isEmpty)
    }

    @Test("名单文件坏了当空名单：最坏是多传一次，不会漏传")
    func ledgerBrokenFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "media-ledger-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "uploaded-media.json")
        try Data("不是 JSON".utf8).write(to: url)

        let ledger = MediaUploadLedger(url: url)
        #expect(ledger.load().isEmpty)
    }

    @Test("配额不足不重试，限流要拆批，瞬时错误要退避")
    func decisions() {
        #expect(MediaUploadPolicy.decision(for: CKError(.quotaExceeded), attempt: 0)
            == .stop(reason: "iCloud 空间不足，图片暂时传不上去"))
        #expect(MediaUploadPolicy.decision(for: CKError(.limitExceeded), attempt: 0) == .splitBatch)
        #expect(MediaUploadPolicy.decision(for: CKError(.serviceUnavailable), attempt: 0)
            == .retry(after: MediaUploadPolicy.retryDelay(for: CKError(.serviceUnavailable), attempt: 0)))
        #expect(MediaUploadPolicy.decision(for: CKError(.zoneBusy), attempt: 0) == .retry(after: 2))
    }

    @Test("重试次数到了就交给下一次扫描")
    func givesUpAfterMaxAttempts() {
        let error = CKError(.networkFailure)
        #expect(MediaUploadPolicy.decision(for: error, attempt: 4, maxAttempts: 5) != .giveUp)
        #expect(MediaUploadPolicy.decision(for: error, attempt: 5, maxAttempts: 5) == .giveUp)
    }

    @Test("退避按次数翻倍，错误里带了重试秒数就用它")
    func retryDelay() {
        let plain = NSError(domain: "test", code: 1)
        #expect(MediaUploadPolicy.retryDelay(for: plain, attempt: 0) == 2)
        #expect(MediaUploadPolicy.retryDelay(for: plain, attempt: 1) == 4)
        #expect(MediaUploadPolicy.retryDelay(for: plain, attempt: 20) == MediaUploadPolicy.maximumDelay)

        var info: [String: Any] = [CKErrorRetryAfterKey: 42.0]
        let withHint = NSError(domain: CKError.errorDomain, code: CKError.networkFailure.rawValue, userInfo: info)
        info[CKErrorRetryAfterKey] = 42.0
        #expect(MediaUploadPolicy.retryDelay(for: withHint, attempt: 0) == 42)
    }

    @Test("拆批时一批越来越小，最少一张")
    func batchSize() {
        #expect(MediaUploadPolicy.batchSize(for: 0) == 20)
        #expect(MediaUploadPolicy.batchSize(for: 1) == 10)
        #expect(MediaUploadPolicy.batchSize(for: 5) == 1)
        #expect(MediaUploadPolicy.batchSize(for: 9) == 1)
    }
}
