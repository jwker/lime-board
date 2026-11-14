import Foundation

/// 本机记的「已经传上去了」的文件名名单。
///
/// 待传集合 = 数据库里被引用的文件名 − 这份名单。名单放本机而不是每次查云端：
/// 图片记录随用图增长，查云端要分页拉全部记录名，扫描越来越贵；本机文件是 O(1)。
///
/// 云端记录从不删除，所以「本地说传过了、云端其实没有」只可能来自换账号，
/// 换账号或重置容器时清空这份名单即可。
public nonisolated struct MediaUploadLedger: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// 名单文件的位置：在图片目录的根下，跟着配置切。
    public static func url(for store: ImageStore) -> URL {
        store.root.appending(path: "uploaded-media.json", directoryHint: .notDirectory)
    }

    /// 读出已上传名单。文件不存在或坏了都当空名单：最坏是多传一次，不会漏传。
    public func load() -> Set<String> {
        guard let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(names)
    }

    public func save(_ names: Set<String>) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(names.sorted())
        try data.write(to: url, options: .atomic)
    }

    /// 清空。换账号或重置容器后调用：云端那份记录属于旧账号。
    public func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
