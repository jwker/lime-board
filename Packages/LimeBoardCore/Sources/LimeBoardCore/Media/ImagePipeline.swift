import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 图片的解码、降采样、模糊与编码。所有函数只处理值类型与 `CGImage`，可以放到后台执行。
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

    /// 生成滚动时直接使用的模糊底图，避免实时做高斯模糊。
    public static func blurred(_ image: CGImage, radius: Double) -> CGImage {
        let input = CIImage(cgImage: image)
        let clamped = input.clampedToExtent()
        let filter = CIFilter(name: "CIGaussianBlur")
        filter?.setValue(clamped, forKey: kCIInputImageKey)
        filter?.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter?.outputImage?.cropped(to: input.extent) else { return image }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: input.extent) ?? image
    }

    public static func thumbnail(_ data: Data, maxEdge: Int) throws -> Data {
        let image = try downsampled(data, maxEdge: maxEdge)
        return try jpegData(from: image, quality: 0.82)
    }

    public static func blurredBackground(_ data: Data, maxEdge: Int, radius: Double = 24) throws -> Data {
        let image = try downsampled(data, maxEdge: maxEdge)
        return try jpegData(from: blurred(image, radius: radius), quality: 0.75)
    }
}
