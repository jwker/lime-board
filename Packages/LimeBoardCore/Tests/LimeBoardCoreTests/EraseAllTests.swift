import Foundation
import Testing
@testable import LimeBoardCore

/// 「清空本机数据」：删掉本机库里所有记录与图片。
@MainActor
@Suite("清空本机数据")
struct EraseAllTests {
    @Test("清空后空间、看板、列、卡片都没了")
    func erasesEverything() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        #expect(try repository.spaceList().count == 1)

        try repository.eraseAll()

        #expect(try repository.spaceList().isEmpty)
        // 被删掉的空间与列已经不在了，再查会报找不到。
        #expect(throws: RepositoryError.notFound("空间")) {
            try repository.boards(in: fixture.spaceID)
        }
        #expect(throws: RepositoryError.notFound("列")) {
            try repository.cards(inColumn: fixture.todoID)
        }
    }

    @Test("清空后还能继续建东西")
    func usableAfterErase() throws {
        let fixture = try Fixture()
        try fixture.repository.eraseAll()

        let spaceID = try fixture.repository.createSpace(name: "新的")
        #expect(try fixture.repository.spaceList().map(\.name) == ["新的"])
        _ = spaceID
    }

    @Test("清空图片目录里的文件")
    func erasesImages() throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "limeboard-erase-images-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let store = ImageStore(root: base.appending(path: "media", directoryHint: .isDirectory))
        try store.prepare()
        // 一张 1×1 的 PNG，图片管线要真的能解开它。
        let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        _ = try store.saveOriginal(data, in: .covers)
        _ = try store.saveOriginal(data, in: .backgrounds)
        #expect(try store.totalBytes() > 0)

        let removed = try store.removeAll()

        #expect(removed == 2)
        #expect(try store.totalBytes() == 0)
    }
}
