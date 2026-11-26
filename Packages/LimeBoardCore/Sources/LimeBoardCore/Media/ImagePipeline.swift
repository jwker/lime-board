import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 图片的解码、降采样与编码。所有函数只处理值类型与 `CGImage`，可以放到后台执行。
public nonisolated enum ImagePipeline {
    public enum PipelineError: Error {
        case cannotDecode
        case cannotEncode
    }

    public static func pixelSize(of data: Data) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw PipelineError.cannotDecode
        }
        return (width, height)
    }

    /// 按最长边降采样。不要先解码原图再缩放，几百张封面会明显掉帧。
    public static func downsampled(_ data: Data, maxEdge: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw PipelineError.cannotDecode
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PipelineError.cannotDecode
        }
        return image
    }

    public static func jpegData(from image: CGImage, quality: Double) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw PipelineError.cannotEncode
        }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw PipelineError.cannotEncode
        }
        return output as Data
    }

    public static func thumbnail(_ data: Data, maxEdge: Int) throws -> Data {
        let image = try downsampled(data, maxEdge: maxEdge)
        return try jpegData(from: image, quality: 0.82)
    }

    /// 看板背景用的展示图。只降采样，不做模糊：背景图是详情页与首页整块看板的底子，
    /// 糊掉之后用户看到的就是一张看不清的照片。
    public static func backgroundImage(_ data: Data, maxEdge: Int) throws -> Data {
        let image = try downsampled(data, maxEdge: maxEdge)
        return try jpegData(from: image, quality: 0.82)
    }
}
