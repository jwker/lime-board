import Foundation
import LimeBoardCore
import SwiftUI

import UIKit

/// 导出一个空间。
///
/// 导出物是一个文件夹：一份 JSON、每个看板一个 Markdown、一个 images 目录。
/// 先写到临时目录，再交给分享面板。
public enum SpaceExportAction {
    /// 导出一个空间，返回写好的文件夹位置。用户取消时返回 nil。
    @MainActor
    public static func export(space: SpaceSummary, transfer: SpaceTransfer) throws -> URL? {
        let payload = try transfer.exportSpace(space.id)
        return try transfer.write(payload, into: FileManager.default.temporaryDirectory)
    }
}

/// iOS 上把导出的文件夹交给分享面板。文件夹会被系统打包成一份，接收方展开就是那个目录。
public struct SpaceExportShareSheet: UIViewControllerRepresentable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [folder], applicationActivities: nil)
    }

    public func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
