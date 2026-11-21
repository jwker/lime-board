import Foundation
import Testing
@testable import LimeBoardCore

@Suite("整库副本")
struct StoreBackupsTests {
    func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func writeStore(for profile: SyncProfile, in base: URL) throws {
        let url = ModelContainerFactory.storeURL(for: profile, in: base)
        try Data("库".utf8).write(to: url)
        try Data("wal".utf8).write(to: URL(filePath: url.path + "-wal"))
    }

    @Test("一天只留一份，同一天再启动不重复复制")
    func oncePerDay() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        try writeStore(for: .production, in: base)

        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        let evening = morning.addingTimeInterval(60 * 60 * 8)

        #expect(StoreBackups.makeDaily(for: .production, in: base, at: morning) != nil)
        #expect(StoreBackups.makeDaily(for: .production, in: base, at: evening) == nil)
        #expect(StoreBackups.copies(for: .production, in: base).count == 1)
    }

    @Test("副本带上 -wal，否则里面可能少最近改动")
    func copiesWAL() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        try writeStore(for: .production, in: base)

        let copy = try #require(StoreBackups.makeDaily(for: .production, in: base))
        #expect(FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: copy.path + "-wal"))
    }

    @Test("最多留三份，更旧的连附属文件一起删")
    func prunesToThree() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        try writeStore(for: .production, in: base)

        var date = Date(timeIntervalSince1970: 1_800_000_000)
        var made: [String] = []
        for _ in 0..<5 {
            let copy = try #require(StoreBackups.makeDaily(for: .production, in: base, at: date))
            made.append(copy.lastPathComponent)
            date = date.addingTimeInterval(60 * 60 * 24)
        }

        let copies = StoreBackups.copies(for: .production, in: base).map(\.lastPathComponent)
        #expect(copies.count == 3)
        // 留下的就是最近三天。
        #expect(copies == Array(made.suffix(3)))
        let remaining = try FileManager.default.contentsOfDirectory(atPath: base.path)
        // 主文件三个、附属文件三个，再加原始库两个。
        #expect(remaining.count == 8)
    }

    @Test("库文件不存在时什么都不做")
    func noStoreNoBackup() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(StoreBackups.makeDaily(for: .developer, in: base) == nil)
        #expect(StoreBackups.copies(for: .developer, in: base).isEmpty)
    }

    @Test("副本按配置分开，不会混进另一个配置的文件")
    func perProfile() throws {
        let base = try makeBase()
        defer { try? FileManager.default.removeItem(at: base) }
        try writeStore(for: .developer, in: base)
        try writeStore(for: .production, in: base)

        #expect(StoreBackups.makeDaily(for: .developer, in: base) != nil)
        #expect(StoreBackups.copies(for: .production, in: base).isEmpty)
    }
}
