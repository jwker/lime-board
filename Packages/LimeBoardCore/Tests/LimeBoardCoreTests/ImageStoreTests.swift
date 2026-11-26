import Foundation
import Testing
@testable import LimeBoardCore

@Suite("图片存储")
struct ImageStoreTests {

    @Test("保存封面时降采样并按内容哈希命名")
    func saveCover() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let data = makeTestImageData(width: 3000, height: 2000)
        let stored = try store.saveOriginal(data, in: .covers)

        #expect(stored.name.hasSuffix(".jpg"))
        #expect(stored.name.count == 20)
        #expect(max(stored.pixelWidth, stored.pixelHeight) <= ImageStore.originalMaxEdge)
        #expect(store.exists(stored.name, in: .covers))
    }

    @Test("同一张图保存两次只占一份空间")
    func deduplication() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let data = makeTestImageData(width: 800, height: 600)
        let first = try store.saveOriginal(data, in: .covers)
        let second = try store.saveOriginal(data, in: .covers)

        #expect(first.name == second.name)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.directory(.covers).path)
        #expect(files.count == 1)
    }

    @Test("缩略图与背景图分开命名，都写入 thumbnails")
    func thumbnailAndBackgroundImage() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let data = makeTestImageData(width: 3000, height: 2000)
        let stored = try store.saveOriginal(data, in: .backgrounds)
        let thumbnailName = try store.saveThumbnail(data, name: stored.name)
        let backgroundName = try store.saveBackgroundImage(data, name: stored.name)

        // 两种派生图分开命名，同一张图既当封面又当背景时不会互相覆盖。
        #expect(thumbnailName != backgroundName)
        #expect(thumbnailName.hasSuffix("@thumb.jpg"))
        #expect(backgroundName.hasSuffix("@bg.jpg"))
        #expect(store.exists(thumbnailName, in: .thumbnails))
        #expect(store.exists(backgroundName, in: .thumbnails))

        let thumbnailSize = try ImagePipeline.pixelSize(of: Data(contentsOf: store.url(for: thumbnailName, in: .thumbnails)))
        #expect(thumbnailSize.width == ImageStore.thumbnailWidth)

        let backgroundSize = try ImagePipeline.pixelSize(of: Data(contentsOf: store.url(for: backgroundName, in: .thumbnails)))
        #expect(max(backgroundSize.width, backgroundSize.height) == ImageStore.backgroundImageWidth)
    }

    @Test("只清理无引用且超过保留期的文件")
    func orphans() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let keep = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .covers)
        let drop = try store.saveOriginal(
            makeTestImageData(width: 400, height: 300, red: 0.9, green: 0.1, blue: 0.1),
            in: .covers
        )

        let removed = try store.removeOrphans(referenced: [keep.name], olderThan: 0)
        #expect(removed == 1)
        #expect(store.exists(keep.name, in: .covers))
        #expect(!store.exists(drop.name, in: .covers))
    }

    @Test("派生文件随原图一起保留")
    func orphanKeepsDerived() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let data = makeTestImageData(width: 900, height: 600)
        let stored = try store.saveOriginal(data, in: .covers)
        try store.saveThumbnail(data, name: stored.name)

        let removed = try store.removeOrphans(referenced: [stored.name], olderThan: 0)
        #expect(removed == 0)
        #expect(store.exists(stored.name, in: .covers))
        #expect(store.exists(ImageStore.derivedNames(for: stored.name)[0], in: .thumbnails))
    }

    @Test("附件目录存原图，同一张图存两次只有一个文件")
    func attachmentsDeduplicate() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let data = makeTestImageData(width: 900, height: 600)
        let first = try store.saveOriginal(data, in: .attachments)
        let second = try store.saveOriginal(data, in: .attachments)

        #expect(first.name == second.name)
        #expect(store.exists(first.name, in: .attachments))
        #expect(store.directory(.attachments).lastPathComponent == "attachments")
        let files = try FileManager.default.contentsOfDirectory(atPath: store.directory(.attachments).path)
        #expect(files.count == 1)
        // 附件只存原图，不派生缩略图与背景图。
        #expect(!store.exists(ImageStore.derivedNames(for: first.name)[0], in: .thumbnails))
        #expect(!store.exists(ImageStore.derivedNames(for: first.name)[1], in: .thumbnails))
    }

    @Test("孤儿清理不删被引用的附件，删掉没人引用的")
    func attachmentOrphans() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let keep = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .attachments)
        let drop = try store.saveOriginal(
            makeTestImageData(width: 400, height: 300, red: 0.1, green: 0.2, blue: 0.9),
            in: .attachments
        )

        let removed = try store.removeOrphans(referenced: [keep.name], olderThan: 0)
        #expect(removed == 1)
        #expect(store.exists(keep.name, in: .attachments))
        #expect(!store.exists(drop.name, in: .attachments))
    }

    @Test("清空本机图片时附件也清掉，占用一起算")
    func removeAllClearsAttachments() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        _ = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .attachments)
        #expect(try store.totalBytes() > 0)

        #expect(try store.removeAll() == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.directory(.attachments).path)
        #expect(files.isEmpty)
        #expect(try store.totalBytes() == 0)
    }

    @Test("保留期内不清理")
    func retainsRecentOrphans() throws {
        let store = makeTemporaryImageStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let drop = try store.saveOriginal(makeTestImageData(width: 400, height: 300), in: .covers)
        let removed = try store.removeOrphans(referenced: [], olderThan: 7 * 24 * 3600)
        #expect(removed == 0)
        #expect(store.exists(drop.name, in: .covers))
    }
}

@Suite("文字对比度")
struct ContrastColorTests {

    @Test("浅色背景用深色文字")
    func lightBackground() {
        #expect(ContrastColor.prefersDarkText(onHex: "#FFFFFF"))
        #expect(ContrastColor.textColor(onHex: "#F5F5F5") == ContrastColor.darkText)
    }

    @Test("深色背景用浅色文字")
    func darkBackground() {
        #expect(!ContrastColor.prefersDarkText(onHex: "#1C1C1E"))
        #expect(ContrastColor.textColor(onHex: "#0A3D2C") == ContrastColor.lightText)
    }

    @Test("黑白对比度接近 21:1")
    func ratio() throws {
        let ratio = try #require(ContrastColor.contrastRatio("#000000", "#FFFFFF"))
        #expect(ratio > 20.9 && ratio < 21.1)
        #expect(try #require(ContrastColor.contrastRatio("#777777", "#777777")) == 1)
    }

    @Test("支持三位缩写与不带井号")
    func hexFormats() {
        #expect(ContrastColor.relativeLuminance(ofHex: "#fff") != nil)
        #expect(ContrastColor.relativeLuminance(ofHex: "ffffff") != nil)
        #expect(ContrastColor.relativeLuminance(ofHex: "zzz") == nil)
    }
}
