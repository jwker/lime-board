import Foundation

/// 账号切换前自动导出的备份文件。
///
/// 一份文件装下所有看板的导出结果。格式与单看板导出同样是 JSON，`schemaVersion`
/// 从第一版就写——用户手里这份文件可能被任何工具打开，格式不能无声变化。
public nonisolated struct SyncBackupDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var boards: [BoardExportDocument]

    public init(schemaVersion: Int = 1, exportedAt: Date, boards: [BoardExportDocument]) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.boards = boards
    }
}

public nonisolated enum SyncBackup {
    /// 文件名里的时间戳，固定用 UTC 与 POSIX 区域，避免换台设备读出不同名字。
    static let nameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    public static func fileName(at date: Date) -> String {
        "LimeBoard-backup-\(nameFormatter.string(from: date)).json"
    }

    /// 写一份备份，返回文件位置。同名文件已存在时用 `-2`、`-3` 依次避让。
    @discardableResult
    public static func write(
        _ boards: [BoardExportDocument],
        to base: URL,
        at date: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        let document = SyncBackupDocument(exportedAt: date, boards: boards)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var url = base.appending(path: fileName(at: date), directoryHint: .notDirectory)
        var attempt = 2
        while fileManager.fileExists(atPath: url.path) {
            url = base.appending(
                path: fileName(at: date).replacingOccurrences(of: ".json", with: "-\(attempt).json"),
                directoryHint: .notDirectory
            )
            attempt += 1
        }
        try encoder.encode(document).write(to: url, options: .atomic)
        return url
    }

    @discardableResult
    public static func write(
        _ boards: [BoardExportDocument],
        at date: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        try write(
            boards,
            to: try AppStorage.applicationSupport(fileManager: fileManager),
            at: date,
            fileManager: fileManager
        )
    }
}

public extension SyncBackup {
    /// 收集所有未归档看板的导出结果。账号切换前调用，随后交给 `write(_:at:)`。
    ///
    /// 读的是仓储接口，与界面无关；单个看板导出失败会跳过，不中断整份备份。
    @MainActor
    static func exportAllBoards(
        from repository: SwiftDataBoardRepository,
        at date: Date = .now
    ) throws -> [BoardExportDocument] {
        var documents: [BoardExportDocument] = []
        for space in try repository.spaceList() {
            for board in try repository.boards(in: space.id) {
                guard let data = try? repository.exportBoard(board.id, at: date),
                      let document = try? BoardExporter.decode(data) else { continue }
                documents.append(document)
            }
        }
        return documents
    }
}
