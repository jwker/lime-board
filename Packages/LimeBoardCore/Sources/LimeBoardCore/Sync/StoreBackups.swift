import Foundation

/// 本机库的每日副本。
///
/// 别把这条当成备份功能的替代品：它只防「库被清空了，手上什么都没有」这一种情况。
/// 系统关掉某个 App 的 iCloud、容器被重建、清库代码出问题，都可能让本机库变空，
/// 而那时用户在应用里看不到任何东西。每天留一份，最多留三份，起码能回滚。
///
/// 副本在打开数据库之前做：那时候没有容器开着这个文件，复制出来的是干净的一份。
public nonisolated enum StoreBackups {
    /// 最多留几份。
    static let keep = 3

    /// 今天还没有副本就复制一份，返回新副本的主文件路径；已有或没库文件时返回 `nil`。
    @discardableResult
    public static func makeDaily(
        for profile: SyncProfile,
        at date: Date = .now,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let base = try? AppStorage.applicationSupport(fileManager: fileManager) else { return nil }
        return makeDaily(for: profile, in: base, at: date, fileManager: fileManager)
    }

    @discardableResult
    public static func makeDaily(
        for profile: SyncProfile,
        in base: URL,
        at date: Date = .now,
        fileManager: FileManager = .default
    ) -> URL? {
        let store = ModelContainerFactory.storeURL(for: profile, in: base)
        guard fileManager.fileExists(atPath: store.path) else { return nil }

        let stamp = ModelContainerFactory.backupFormatter.string(from: date)
        let day = String(stamp.prefix(8))
        let existing = copies(for: profile, in: base, fileManager: fileManager)
        guard !existing.contains(where: { $0.lastPathComponent.contains(".bak-\(day)-") }) else { return nil }

        guard let copied = try? ModelContainerFactory.copyStoreAside(
            for: profile,
            in: base,
            at: date,
            fileManager: fileManager
        ) else { return nil }

        prune(for: profile, in: base, fileManager: fileManager)
        return copied
    }

    /// 现有的副本主文件，按时间从旧到新。
    public static func copies(
        for profile: SyncProfile,
        in base: URL,
        fileManager: FileManager = .default
    ) -> [URL] {
        let store = ModelContainerFactory.storeURL(for: profile, in: base)
        let prefix = store.lastPathComponent + ".bak-"
        let names = (try? fileManager.contentsOfDirectory(atPath: base.path)) ?? []
        return names
            .filter { $0.hasPrefix(prefix) && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }
            .sorted()
            .map { base.appending(path: $0, directoryHint: .notDirectory) }
    }

    public static func copies(for profile: SyncProfile, fileManager: FileManager = .default) -> [URL] {
        guard let base = try? AppStorage.applicationSupport(fileManager: fileManager) else { return [] }
        return copies(for: profile, in: base, fileManager: fileManager)
    }

    /// 最新一份副本的主文件。诊断页显示它，出问题时能告诉用户去哪儿找。
    public static func latest(for profile: SyncProfile, fileManager: FileManager = .default) -> URL? {
        copies(for: profile, fileManager: fileManager).last
    }

    /// 只留最新的 `keep` 份，更旧的连 `-wal`、`-shm` 一起删。
    static func prune(for profile: SyncProfile, in base: URL, fileManager: FileManager = .default) {
        let all = copies(for: profile, in: base, fileManager: fileManager)
        guard all.count > keep else { return }
        for url in all.dropLast(keep) {
            for suffix in ["", "-wal", "-shm"] {
                try? fileManager.removeItem(at: URL(filePath: url.path + suffix))
            }
        }
    }
}
