import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// 拖列时随手指移动的最小数据：只有列 id。
///
/// 内容类型与卡片的 `.json` 分开：卡片容器嵌在列容器里面，两层同时接拖拽时，
/// 落点不能把另一种载荷当成列或卡片解出来。
public struct ColumnDragPayload: Codable, Hashable, Sendable, Identifiable, Transferable {
    public var id: UUID

    public init(id: UUID) {
        self.id = id
    }

    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}
