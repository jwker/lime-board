import Foundation

/// 应用数据目录：数据库、图片与账号元数据都放在这里。
///
/// 只提供目录本身，具体文件名由调用方按 `SyncProfile` 拼，避免两处各写一套路径规则。
nonisolated enum AppStorage {
    static func applicationSupport(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }
}
