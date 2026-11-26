import CryptoKit
import Foundation

/// 图片文件仓库。文件名是内容哈希，同一张图重复选中不会占两份空间。
/// 数据库里只存文件名，不存路径：容器路径在不同设备、不同安装之间会变。
public nonisolated struct ImageStore: Sendable {
    public nonisolated enum Folder: String, Sendable {
        case covers
        case backgrounds
        case thumbnails
        /// 描述与评论里的图片。只存原图，不派生缩略图与背景图。
        case attachments

        /// 仓库会读写的全部目录。新增用途时要同时加进来，孤儿清理、清空与目录统计才不会漏掉。
        static let all: [Folder] = [.covers, .backgrounds, .thumbnails, .attachments]
    }

    public struct StoredImage: Hashable, Sendable {
        public var name: String
        public var pixelWidth: Int
        public var pixelHeight: Int
    }

    public static let originalMaxEdge = 2048
    public static let thumbnailWidth = 600
    /// 与 `originalMaxEdge` 一致：背景图要铺满 iPad Pro 横屏（约 2732 像素宽），再小就要放大。
    public static let backgroundImageWidth = 2048

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    private var fileManager: FileManager { .default }

    /// 配置对应的图片目录：Application Support 下的目录名随配置切。这个目录默认不存在，必须创建。
    ///
    /// 目录必须跟数据库一起切：`removeOrphans` 按「数据库无引用且超过 7 天未修改」删文件，
    /// 两个库共用一个目录时，调试构建会删掉正式构建仍在引用的封面。
    public static func root(for profile: SyncProfile, in base: URL) -> URL {
        base.appending(path: profile.mediaDirectoryName, directoryHint: .isDirectory)
    }

    public static func root(for profile: SyncProfile, fileManager: FileManager = .default) throws -> URL {
        try root(for: profile, in: AppStorage.applicationSupport(fileManager: fileManager))
    }

    public func prepare() throws {
        for folder in Folder.all {
            try fileManager.createDirectory(at: directory(folder), withIntermediateDirectories: true)
        }
    }

    public func directory(_ folder: Folder) -> URL {
        root.appending(path: folder.rawValue, directoryHint: .isDirectory)
    }

    public func url(for name: String, in folder: Folder) -> URL {
        directory(folder).appending(path: name, directoryHint: .notDirectory)
    }

    public func exists(_ name: String, in folder: Folder) -> Bool {
        fileManager.fileExists(atPath: url(for: name, in: folder).path)
    }

    /// 保存原图：长边不超过 `originalMaxEdge`，重编码为 JPEG。
    /// 同时写出卡片封面缩略图或看板背景图，由调用方按用途选择。
    public func saveOriginal(_ data: Data, in folder: Folder, quality: Double = 0.85) throws -> StoredImage {
        try prepare()
        let image = try ImagePipeline.downsampled(data, maxEdge: Self.originalMaxEdge)
        let jpeg = try ImagePipeline.jpegData(from: image, quality: quality)
        let name = Self.hashName(for: jpeg)
        let destination = url(for: name, in: folder)
        if !fileManager.fileExists(atPath: destination.path) {
            try jpeg.write(to: destination, options: .atomic)
        }
        return StoredImage(name: name, pixelWidth: image.width, pixelHeight: image.height)
    }

    /// 由原图名派生的文件名。缩略图与背景图分开命名，
    /// 否则同一张图既当封面又当背景时会互相覆盖。
    public static func derivedNames(for originalName: String) -> [String] {
        let stem = originalName.hasSuffix(".jpg") ? String(originalName.dropLast(4)) : originalName
        return ["\(stem)@thumb.jpg", "\(stem)@bg.jpg"]
    }

    /// 卡片封面缩略图。
    @discardableResult
    public func saveThumbnail(_ data: Data, name: String) throws -> String {
        try prepare()
        let derived = Self.derivedNames(for: name)[0]
        let jpeg = try ImagePipeline.thumbnail(data, maxEdge: Self.thumbnailWidth)
        try jpeg.write(to: url(for: derived, in: .thumbnails), options: .atomic)
        return derived
    }

    /// 看板背景的展示图：降采样后重编码，不做模糊。
    @discardableResult
    public func saveBackgroundImage(_ data: Data, name: String) throws -> String {
        try prepare()
        let derived = Self.derivedNames(for: name)[1]
        let jpeg = try ImagePipeline.backgroundImage(data, maxEdge: Self.backgroundImageWidth)
        try jpeg.write(to: url(for: derived, in: .thumbnails), options: .atomic)
        return derived
    }

    /// 删除没有任何记录引用、且超过保留期的文件。
    /// 归档对象仍然引用自己的文件，所以这里不会碰归档数据。
    @discardableResult
    public func removeOrphans(
        referenced: Set<String>,
        olderThan: TimeInterval = 7 * 24 * 3600,
        now: Date = .now
    ) throws -> Int {
        // 派生文件（缩略图、背景图）由原图名推导，一并视为被引用。
        var valid = referenced
        for name in referenced {
            valid.formUnion(Self.derivedNames(for: name))
        }

        var removed = 0
        for folder in Folder.all {
            let directoryURL = directory(folder)
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for fileURL in contents where !valid.contains(fileURL.lastPathComponent) {
                let modified = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                guard now.timeIntervalSince(modified) > olderThan else { continue }
                try fileManager.removeItem(at: fileURL)
                removed += 1
            }
        }
        return removed
    }

    /// 删掉本机全部图片：封面、背景、缩略图、附件四个目录里的文件都清空。
    ///
    /// 给「清空本机数据」用。清完目录还在，只是空的。
    @discardableResult
    public func removeAll() throws -> Int {
        var removed = 0
        for folder in Folder.all {
            let directoryURL = directory(folder)
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for fileURL in contents {
                try? fileManager.removeItem(at: fileURL)
                removed += 1
            }
        }
        return removed
    }

    public func totalBytes() throws -> Int64 {
        var total: Int64 = 0
        for folder in Folder.all {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directory(folder),
                includingPropertiesForKeys: [.fileSizeKey]
            ) else { continue }
            for fileURL in contents {
                let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                total += Int64(size)
            }
        }
        return total
    }

    /// 内容哈希做文件名：前 16 位十六进制，足够避免碰撞，又不至于名字太长。
    public static func hashName(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(16)) + ".jpg"
    }
}
