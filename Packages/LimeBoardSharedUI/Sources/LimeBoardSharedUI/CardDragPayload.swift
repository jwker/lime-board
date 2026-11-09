import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// 拖拽时随手指移动的最小数据：只有卡片 id。
/// 用容器拖拽时系统需要可传输的载荷，完整的卡片内容不必参与序列化。
public struct CardDragPayload: Codable, Hashable, Sendable, Identifiable, Transferable {
    public var id: UUID

    public init(id: UUID) {
        self.id = id
    }

    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}
