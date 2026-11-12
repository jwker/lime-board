import Foundation
import Testing
@testable import LimeBoardCore

@Suite("SYNC配置")
struct SyncProfileTests {
    @Test("只有 local 不连 CloudKit，另外两个的容器标识带前缀且互不相同")
    func containerIdentifiers() {
        #expect(SyncProfile.local.containerIdentifier == nil)

        let developer = SyncProfile.developer.containerIdentifier
        let production = SyncProfile.production.containerIdentifier
        #expect(developer?.hasPrefix("iCloud.") == true)
        #expect(production?.hasPrefix("iCloud.") == true)
        #expect(developer != production)
        #expect(developer == SyncProfile.developerContainerIdentifier)
        #expect(production == SyncProfile.productionContainerIdentifier)
    }

    @Test("三个配置的数据库文件与图片目录互不相同")
    func filesAreDistinct() {
        let databases = Set(SyncProfile.allCases.map(\.databaseFileName))
        let media = Set(SyncProfile.allCases.map(\.mediaDirectoryName))
        #expect(databases.count == SyncProfile.allCases.count)
        #expect(media.count == SyncProfile.allCases.count)
    }

    @Test("生产配置沿用现有文件名，老数据原地保留")
    func productionKeepsExistingNames() {
        #expect(SyncProfile.production.databaseFileName == "LimeBoard.store")
        #expect(SyncProfile.production.mediaDirectoryName == "media")
    }

    @Test("数据库与图片目录都落在给定的基准目录下")
    func locationsUseBaseDirectory() {
        let base = URL(filePath: "/tmp/limeboard-test", directoryHint: .isDirectory)
        for profile in SyncProfile.allCases {
            let database = ModelContainerFactory.storeURL(for: profile, in: base)
            let media = ImageStore.root(for: profile, in: base)
            #expect(database.lastPathComponent == profile.databaseFileName)
            #expect(media.lastPathComponent == profile.mediaDirectoryName)
            #expect(database.deletingLastPathComponent().path == base.path)
            #expect(media.deletingLastPathComponent().path == base.path)
        }
    }

    @Test("启动参数能覆盖配置，取值不认识时忽略")
    func launchArgumentOverride() {
        #expect(SyncProfile.override(in: ["-syncProfile", "local"]) == .local)
        #expect(SyncProfile.override(in: ["-syncProfile", "developer"]) == .developer)
        #expect(SyncProfile.override(in: ["-seedDemo", "-syncProfile", "production"]) == .production)
        #expect(SyncProfile.override(in: ["-syncProfile"]) == nil)
        #expect(SyncProfile.override(in: ["-syncProfile", "staging"]) == nil)
        #expect(SyncProfile.override(in: ["-seedDemo"]) == nil)
    }

    @Test("禁止覆盖时一律用编译条件给出的取值")
    func resolveRespectsBuildConfiguration() {
        let arguments = ["-syncProfile", "local"]
        #expect(SyncProfile.resolve(fallback: .production, arguments: arguments, allowOverride: false) == .production)
        #expect(SyncProfile.resolve(fallback: .production, arguments: arguments, allowOverride: true) == .local)
        #expect(SyncProfile.resolve(fallback: .developer, arguments: [], allowOverride: true) == .developer)
    }

    @Test("清空只影响当前配置，另外两份的数据与图片目录都还在")
    func eraseOnlyAffectsItsOwnProfile() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory
            .appending(path: "limeboard-erase-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: base) }

        for profile in SyncProfile.allCases {
            let database = ModelContainerFactory.storeURL(for: profile, in: base)
            for suffix in ["", "-shm", "-wal"] {
                try Data().write(to: URL(filePath: database.path + suffix))
            }
            let media = ImageStore.root(for: profile, in: base)
            try fileManager.createDirectory(at: media, withIntermediateDirectories: true)
            try Data().write(to: media.appending(path: "cover.jpg"))
        }

        try ModelContainerFactory.eraseStore(for: .developer, in: base)

        for profile in SyncProfile.allCases {
            let survives = profile != .developer
            let database = ModelContainerFactory.storeURL(for: profile, in: base)
            let media = ImageStore.root(for: profile, in: base)
            #expect(fileManager.fileExists(atPath: database.path) == survives, "\(profile) 的数据库")
            #expect(fileManager.fileExists(atPath: database.path + "-wal") == survives, "\(profile) 的 wal")
            #expect(fileManager.fileExists(atPath: media.path) == survives, "\(profile) 的图片目录")
        }
    }
}
