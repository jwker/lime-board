import CloudKit
import Foundation
import OSLog

/// 自定义 zone 里的图片记录。
///
/// record name 就是文件名（内容哈希），所以同一张图重复上传覆盖同一条记录，天然幂等。
/// 缩略图与模糊底图不传，下载原图后在本机重新生成。
///
/// 云端记录不删：本机孤儿清理只删本地文件，云端那份保留，与「不硬删除」的产品规则一致。
@MainActor
public final class MediaAssetSync {
    /// 自定义 zone 的名字与 record type 同名，方便在 Console 里认。
    public static let zoneName = "MediaAsset"
    public static let recordType = "MediaAsset"

    private let database: CKDatabase
    private let zoneID: CKRecordZone.ID
    private let store: ImageStore
    /// 取不到的图片记在这里，短时间内不再问云端：界面滚动时会反复问同一个名字。
    private var negativeCache: [String: Date] = [:]
    /// 负缓存的时长。
    private static let negativeCacheTTL: TimeInterval = 60
    private let log = Logger(subsystem: "com.jwker.limeboard", category: "media")

    public init(containerIdentifier: String, store: ImageStore) {
        self.database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        self.zoneID = CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName)
        self.store = store
    }

    /// 本机缺这张图时去云端取一次。取到了返回 true。
    ///
    /// 云端没有这条记录、或取失败，都进负缓存：短时间内不再试，避免滚动时反复请求。
    public func fetchIfMissing(name: String, to folder: ImageStore.Folder) async -> Bool {
        if let failedAt = negativeCache[name], Date.now.timeIntervalSince(failedAt) < Self.negativeCacheTTL {
            return false
        }
        if store.exists(name, in: folder) {
            negativeCache.removeValue(forKey: name)
            return true
        }
        do {
            let got = try await download(name: name, to: folder)
            if got {
                negativeCache.removeValue(forKey: name)
                log.debug("图片已取回：\(name, privacy: .public)")
            } else {
                negativeCache[name] = .now
                log.debug("云端没有这张图：\(name, privacy: .public)")
            }
            return got
        } catch {
            negativeCache[name] = .now
            log.error("取图失败 \(name, privacy: .public)：\(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// zone 要先建出来，往不存在的 zone 里写记录会失败。
    public func ensureZone() async throws {
        do {
            _ = try await database.recordZone(for: zoneID)
        } catch {
            _ = try await database.save(CKRecordZone(zoneName: Self.zoneName))
        }
    }

    /// 传一张原图。重复传覆盖同一条记录，不会产生重复记录。
    public func upload(name: String, folder: ImageStore.Folder, byteSize: Int) async throws {
        let fileURL = store.url(for: name, in: folder)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }

        let record = CKRecord(
            recordType: Self.recordType,
            recordID: CKRecord.ID(recordName: name, zoneID: zoneID)
        )
        record["asset"] = CKAsset(fileURL: fileURL)
        record["kind"] = folder.rawValue as CKRecordValue
        record["byteSize"] = byteSize as CKRecordValue
        record["createdAt"] = Date() as CKRecordValue

        let results = try await database.modifyRecords(
            saving: [record],
            deleting: [],
            savePolicy: .allKeys,
            atomically: false
        )
        for (_, result) in results.saveResults {
            _ = try result.get()
        }
        log.debug("图片已上传：\(name, privacy: .public)")
    }

    /// 取一张原图并写进本机目录，顺带重新生成派生图。
    ///
    /// 返回是否真的拿到了图：云端没有这条记录时返回 false，界面继续退回纯色。
    @discardableResult
    public func download(name: String, to folder: ImageStore.Folder) async throws -> Bool {
        let recordID = CKRecord.ID(recordName: name, zoneID: zoneID)
        let record = try await database.record(for: recordID)
        guard let asset = record["asset"] as? CKAsset, let source = asset.fileURL else { return false }
        return try await Self.install(source: source, name: name, folder: folder, store: store)
    }

    /// 把下载到的文件写进目录并生成派生图。解码与缩放在后台做，不占主线程。
    private static func install(
        source: URL,
        name: String,
        folder: ImageStore.Folder,
        store: ImageStore
    ) async throws -> Bool {
        let destination = store.url(for: name, in: folder)
        try await Task.detached(priority: .utility) {
            let manager = FileManager.default
            try manager.createDirectory(
                at: store.directory(folder),
                withIntermediateDirectories: true
            )
            if !manager.fileExists(atPath: destination.path) {
                try manager.copyItem(at: source, to: destination)
            }
            let data = try Data(contentsOf: destination)
            switch folder {
            case .covers:
                try store.saveThumbnail(data, name: name)
            case .backgrounds:
                try store.saveBlurredBackground(data, name: name)
            case .thumbnails, .attachments:
                break
            }
        }.value
        return true
    }
}
