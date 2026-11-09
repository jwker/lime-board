import Foundation

/// 看板背景的三种取值。色值与图标属于界面，不进入数据层，这里只保存标识符。
public nonisolated enum BoardBackgroundKind: String, Codable, CaseIterable, Hashable, Sendable {
    case solid
    case gradient
    case image
}

public nonisolated struct BoardBackground: Hashable, Sendable {
    public var kind: BoardBackgroundKind
    public var colorHex: String?
    public var gradientID: String?
    public var imageName: String?

    public static let defaultSolid = BoardBackground(kind: .solid, colorHex: "#3E8E68")

    public static func solid(_ hex: String) -> BoardBackground {
        BoardBackground(kind: .solid, colorHex: hex)
    }

    public static func gradient(_ id: String) -> BoardBackground {
        BoardBackground(kind: .gradient, gradientID: id)
    }

    public static func image(_ name: String) -> BoardBackground {
        BoardBackground(kind: .image, imageName: name)
    }
}

/// 卡片封面的比例。没有封面时两个比例都不存在，存在性只看 `coverImageName`。
public nonisolated enum CoverAspect: String, Codable, CaseIterable, Hashable, Sendable {
    case wide
    case square
}
