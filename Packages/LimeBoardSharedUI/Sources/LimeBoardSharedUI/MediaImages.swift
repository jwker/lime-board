import LimeBoardCore
import OSLog
import SwiftUI

/// 读取本地图片并按名字缓存。
///
/// 解码放在后台线程：首次访问返回 nil 并在后台解码，完成后递增 `revision`
/// 让读取过它的视图重新求值。视图不需要感知这套机制，只要在 body 里调用
/// `backgroundImage(named:)` / `coverImage(named:)` 即可。
@MainActor
@Observable
public final class MediaImages {
    public static let shared = MediaImages()

    /// 每解码完一张图递增，用来触发依赖它的视图刷新。
    public private(set) var revision = 0

    /// 本机缺图时回调一次：上层可以据此去云端取那张图。
    ///
    /// 只在原图（封面与背景）缺失时回调，派生图缺失是原图还没下来的结果。
    public var onMissingImage: ((String, ImageStore.Folder) -> Void)?

    private let store: ImageStore
    private let log = Logger(subsystem: "com.jwker.limeboard", category: "images")
    private var cache: [String: PlatformImage] = [:]
    /// 取不到的名字与它们的冷却期。滚动时同一个缺失名字会被反复求值，冷却期内不再请求。
    private var missingCooldown = MissingMediaCooldown()
    private var pending: Set<String> = []

    public init(store: ImageStore? = nil) {
        if let store {
            self.store = store
        } else if let root = try? ImageStore.root(for: .production) {
            self.store = ImageStore(root: root)
        } else {
            self.store = ImageStore(root: URL(filePath: NSTemporaryDirectory()))
        }
    }

    /// 看板背景用背景图：降采样到长边 2048，不模糊。缺失时回退原图。
    public func backgroundImage(named name: String) -> Image? {
        let derived = ImageStore.derivedNames(for: name)[1]
        return image(named: derived, in: .thumbnails) ?? image(named: name, in: .backgrounds)
    }

    /// 卡片封面用缩略图，缺失时回退原图。
    public func coverImage(named name: String) -> Image? {
        let derived = ImageStore.derivedNames(for: name)[0]
        return image(named: derived, in: .thumbnails) ?? image(named: name, in: .covers)
    }

    /// 封面原图。放大预览用它：缩略图最长边只有 600，放大看是糊的。
    public func coverOriginalImage(named name: String) -> Image? {
        image(named: name, in: .covers)
    }

    /// 描述与评论里的附件原图。铺满宽度也用原图：长边 2048 的截图缩一半也看得清。
    public func attachmentImage(named name: String) -> Image? {
        image(named: name, in: .attachments)
    }

    private func image(named name: String, in folder: ImageStore.Folder) -> Image? {
        // 读一下 revision，让调用方的 body 建立依赖。
        _ = revision
        let key = "\(folder.rawValue)/\(name)"
        if let cached = cache[key] { return Image(platformImage: cached) }
        guard !missingCooldown.isCoolingDown(name) else { return nil }
        load(name: name, folder: folder, key: key)
        return nil
    }

    private func load(name: String, folder: ImageStore.Folder, key: String) {
        guard !pending.contains(key) else { return }
        pending.insert(key)
        let url = store.url(for: name, in: folder)
        Task.detached(priority: .userInitiated) {
            let data = try? Data(contentsOf: url)
            let decoded = data.flatMap(PlatformImage.init(data:))
            await MainActor.run {
                self.pending.remove(key)
                if let decoded {
                    self.cache[key] = decoded
                    self.missingCooldown.resolve(name)
                    self.revision += 1
                } else {
                    self.missingCooldown.markMissing(name)
                    self.log.debug("图片缺失或无法解码：\(key, privacy: .public)")
                    // 原图缺失才需要去云端取；派生图缺失是原图还没下来。
                    if folder != .thumbnails {
                        self.onMissingImage?(name, folder)
                    }
                }
            }
        }
    }

    /// 让依赖图片的视图重新求值。图片补齐后调一次。
    ///
    /// 顺手清掉缺图冷却：补齐的那张图正好在冷却里时，不清就还得等到冷却结束才显示。
    public func invalidate() {
        missingCooldown.clear()
        revision += 1
    }
}

#if canImport(UIKit)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

extension EnvironmentValues {
    /// 描述与评论里插图时的取图来源。由应用根注入；没注入时图片块画占位块。
    @Entry public var mediaImages: MediaImages? = nil
}

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}
