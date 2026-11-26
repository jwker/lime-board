import CoreGraphics
import Foundation

/// 生成一张有结构的合成图片，用于演示数据与截图。
/// 只用 CoreGraphics，不依赖任何外部素材。
public enum SampleImage {
    public static func makeJPEG(width: Int = 1600, height: Int = 1000) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let rect = CGRect(x: 0, y: 0, width: width, height: height)

        // 背景渐变：左上暖橙，右下青绿
        let colors = [
            CGColor(red: 0.98, green: 0.55, blue: 0.25, alpha: 1),
            CGColor(red: 0.10, green: 0.45, blue: 0.55, alpha: 1)
        ] as CFArray
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: CGFloat(height)),
            end: CGPoint(x: CGFloat(width), y: 0),
            options: []
        )

        // 几个半透明圆，降采样之后依然能看出圆形轮廓，用来验证背景图不模糊
        let circles: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
            (0.22, 0.72, 0.18, CGColor(red: 1, green: 1, blue: 1, alpha: 0.35)),
            (0.62, 0.30, 0.24, CGColor(red: 0.05, green: 0.10, blue: 0.20, alpha: 0.30)),
            (0.85, 0.78, 0.12, CGColor(red: 1, green: 0.95, blue: 0.55, alpha: 0.55))
        ]
        for (x, y, r, color) in circles {
            context.setFillColor(color)
            let radius = r * CGFloat(min(width, height))
            context.fillEllipse(in: CGRect(
                x: x * CGFloat(width) - radius,
                y: y * CGFloat(height) - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }

        let image = context.makeImage()!
        return (try? ImagePipeline.jpegData(from: image, quality: 0.9)) ?? Data()
    }
}
