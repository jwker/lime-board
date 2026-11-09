import CoreGraphics
import Foundation
import Testing
@testable import LimeBoardCore

/// 捕获仓储抛出的错误，便于按 case 断言而不依赖错误文案。
@discardableResult
func captureRepositoryError(_ body: () throws -> Void) -> RepositoryError? {
    do {
        try body()
        return nil
    } catch let error as RepositoryError {
        return error
    } catch {
        return nil
    }
}

/// 断言一次调用因为达到上限而失败，且失败原因是 `limitReached`。
func isLimitReached(_ body: () throws -> Void) -> Bool {
    if case .limitReached = captureRepositoryError(body) { return true }
    return false
}

/// 生成一张纯色 PNG 用于图片管线测试，不依赖任何外部素材。
func makeTestImageData(width: Int, height: Int, red: Double = 0.2, green: Double = 0.6, blue: Double = 0.4) -> Data {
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
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
    let image = context.makeImage()!
    return try! ImagePipeline.jpegData(from: image, quality: 0.9)
}

func makeTemporaryImageStore() -> ImageStore {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "limeboard-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    return ImageStore(root: root)
}
