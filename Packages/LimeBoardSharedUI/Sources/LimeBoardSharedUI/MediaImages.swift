import LimeBoardCore
import OSLog
import SwiftUI

/// 读取本地图片并按名字缓存。数据库里只存文件名，界面通过这里拿到 `Image`。
@MainActor
public final class MediaImages {
    public static let shared = MediaImages()

    private let store: ImageStore
    private let log = Logger(subsystem: "com.jwker.limeboard", category: "images")
    private let cache = NSCache<NSString, ImageBox>()

    public init(store: ImageStore? = nil) {
        if let store {
            self.store = store
        } else if let root = try? ImageStore.defaultRoot() {
            self.store = ImageStore(root: root)
        } else {
            self.store = ImageStore(root: URL(filePath: NSTemporaryDirectory()))
        }
    }

    /// 看板背景用模糊底图，其他情况用缩略图。
    public func backgroundImage(named name: String) -> Image? {
        let derived = ImageStore.derivedNames(for: name)[1]
        return image(named: derived, in: .thumbnails) ?? image(named: name, in: .backgrounds)
    }

    public func coverImage(named name: String) -> Image? {
        let derived = ImageStore.derivedNames(for: name)[0]
        return image(named: derived, in: .thumbnails) ?? image(named: name, in: .covers)
    }

    private func image(named name: String, in folder: ImageStore.Folder) -> Image? {
        if let cached = cache.object(forKey: name as NSString) { return cached.image }
        let url = store.url(for: name, in: folder)
        guard let data = try? Data(contentsOf: url) else {
            log.debug("图片缺失：\(folder.rawValue, privacy: .public)/\(name, privacy: .public)")
            return nil
        }
        #if canImport(UIKit)
        guard let platform = UIImage(data: data) else {
            log.error("图片无法解码：\(name, privacy: .public)")
            return nil
        }
        let image = Image(uiImage: platform)
        #else
        guard let platform = NSImage(data: data) else {
            log.error("图片无法解码：\(name, privacy: .public)")
            return nil
        }
        let image = Image(nsImage: platform)
        #endif
        cache.setObject(ImageBox(image: image), forKey: name as NSString)
        return image
    }
}

private final class ImageBox {
    let image: Image
    init(image: Image) {
        self.image = image
    }
}

