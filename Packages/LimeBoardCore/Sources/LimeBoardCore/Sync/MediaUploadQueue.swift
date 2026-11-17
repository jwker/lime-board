import Foundation
import OSLog

/// 待传图片的上传队列。
///
/// 待传集合 = 数据库里被引用的文件名 − 已经传上去的名单。名单在本机的小文件里，
/// 见 `MediaUploadLedger`。
///
/// 上传时机：存图之后立刻传这一张（`uploadNow`），启动时再扫一遍把漏掉的补上
/// （`scanAndUpload`）。失败按 CloudKit 的错误分类退避，配额错误不重试并给界面一句话。
@MainActor
@Observable
public final class MediaUploadQueue {
    /// 还剩多少张没传上去。
    public private(set) var pendingCount = 0
    /// 上传失败时给界面看的理由（配额不足等）。
    public private(set) var lastFailure: String?

    private let assetSync: MediaAssetSync?
    private let store: ImageStore
    private let ledger: MediaUploadLedger
    private let repository: any BoardRepository
    private var uploaded: Set<String>
    private var zoneReady = false
    private var attempt = 0
    private let log = Logger(subsystem: "com.jwker.limeboard", category: "media")

    public init(
        assetSync: MediaAssetSync?,
        store: ImageStore,
        ledger: MediaUploadLedger,
        repository: any BoardRepository
    ) {
        self.assetSync = assetSync
        self.store = store
        self.ledger = ledger
        self.repository = repository
        self.uploaded = ledger.load()
    }

    /// 换账号或重置容器后调用：云端那份记录属于旧账号，本机名单也要清掉。
    public func resetAfterAccountChange() {
        resetUploadedList()
    }

    /// 清掉「已经传上去」的名单。
    ///
    /// 换账号之后要用（云端那份属于旧账号），本机图片被清空之后也要用
    /// （文件没了，名单不能算数）。
    public func resetUploadedList() {
        uploaded.removeAll()
        ledger.clear()
        pendingCount = 0
        lastFailure = nil
    }

    /// 待传集合：被引用的图片减去已经传上去的。
    ///
    /// 同名的一张图既是封面又是背景时只留一条：内容一样，传一次就够。
    public static func pending(media: [ReferencedMedia], uploaded: Set<String>) -> [ReferencedMedia] {
        var seen = Set<String>()
        return media.filter { seen.insert($0.name).inserted && !uploaded.contains($0.name) }
    }

    /// 存图之后立刻传这一张。
    public func uploadNow(name: String, folder: ImageStore.Folder) async {
        guard let assetSync, !uploaded.contains(name) else { return }
        do {
            try await prepareZone(assetSync)
            try await assetSync.upload(name: name, folder: folder, byteSize: byteSize(of: name, in: folder))
            uploaded.insert(name)
            try? ledger.save(uploaded)
            attempt = 0
            lastFailure = nil
            pendingCount = max(0, pendingCount - 1)
        } catch {
            // 瞬时错误（断网、限流）不当成失败提示：下一次扫描会补上。
            switch MediaUploadPolicy.decision(for: error, attempt: attempt) {
            case .retry:
                attempt += 1
            case .splitBatch:
                attempt += 1
            case .stop(let reason):
                lastFailure = reason
                log.error("图片上传停了：\(reason, privacy: .public)")
            case .giveUp:
                lastFailure = SyncErrorText.message(for: error)
                log.error("图片上传失败：\(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 扫一遍待传集合，把漏掉的补上。
    public func scanAndUpload() async {
        guard let assetSync else { return }
        do {
            try await prepareZone(assetSync)
        } catch {
            lastFailure = SyncErrorText.message(for: error)
            return
        }

        let referenced = (try? repository.referencedMedia()) ?? []
        var pending = Self.pending(media: referenced, uploaded: uploaded)
        pendingCount = pending.count
        guard !pending.isEmpty else { return }

        while !pending.isEmpty {
            let size = MediaUploadPolicy.batchSize(for: attempt)
            let batch = Array(pending.prefix(size))
            do {
                for item in batch {
                    try await assetSync.upload(
                        name: item.name,
                        folder: item.folder,
                        byteSize: byteSize(of: item.name, in: item.folder)
                    )
                    uploaded.insert(item.name)
                }
                try? ledger.save(uploaded)
                attempt = 0
                lastFailure = nil
                pending.removeFirst(batch.count)
                pendingCount = pending.count
            } catch {
                switch MediaUploadPolicy.decision(for: error, attempt: attempt) {
                case .retry(let delay):
                    attempt += 1
                    try? await Task.sleep(for: .seconds(delay))
                case .splitBatch:
                    attempt += 1
                case .stop(let reason):
                    lastFailure = reason
                    log.error("图片上传停了：\(reason, privacy: .public)")
                    return
                case .giveUp:
                    lastFailure = SyncErrorText.message(for: error)
                    return
                }
            }
        }
    }

    private func prepareZone(_ assetSync: MediaAssetSync) async throws {
        guard !zoneReady else { return }
        try await assetSync.ensureZone()
        zoneReady = true
    }

    private func byteSize(of name: String, in folder: ImageStore.Folder) -> Int {
        let url = store.url(for: name, in: folder)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }
}
