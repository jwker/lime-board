import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// 导出的看板 JSON，交给系统的 `ShareLink` 分享或存盘。
public struct BoardExportFile: Transferable {
    public var filename: String
    public var data: Data

    public init(filename: String, data: Data) {
        self.filename = filename
        self.data = data
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { file in
            // 系统只接受文件 URL，先写到临时目录再交出去。
            let url = FileManager.default.temporaryDirectory
                .appending(path: file.filename, directoryHint: .notDirectory)
            try file.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
