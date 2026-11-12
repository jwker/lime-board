import Foundation

/// SYNC配置：决定这份构建的数据往哪走。
///
/// 三个取值对应三份互不相同的本地状态与三个 CloudKit 数据库。取值由编译条件决定，
/// Debug 构建允许用启动参数覆盖；解析结果作为参数传进核心包，核心包不知道构建档位。
///
/// 生产配置沿用现有的文件名 `LimeBoard.store`，这样第一次发布带SYNC的版本时
/// 老用户的本地数据原地保留，CloudKit 首次导出会把它上传，不需要写迁移代码。
public nonisolated enum SyncProfile: String, CaseIterable, Sendable {
    /// 不连 CloudKit，给没有账号的界面开发、预览与自动化测试用。
    case local
    /// 连开发容器的私有库，日常开发与双设备联调用。
    case developer
    /// 连生产容器的私有库，真实用户数据。
    case production

    /// 生产容器的标识。与 entitlements、开发者门户里的容器名必须一致。
    public static let productionContainerIdentifier = "iCloud.com.jiangweiku.limeboard"

    /// 开发容器的标识。开发容器自己的 schema 从头到尾不需要部署。
    public static let developerContainerIdentifier = "iCloud.com.jiangweiku.limeboard.dev"

    /// 覆盖配置取值的启动参数。
    public static let launchArgument = "-syncProfile"

    /// 连接的 CloudKit 容器标识。`local` 返回 `nil`，表示不连 CloudKit。
    public var containerIdentifier: String? {
        switch self {
        case .local: nil
        case .developer: Self.developerContainerIdentifier
        case .production: Self.productionContainerIdentifier
        }
    }

    /// 数据库文件名。三个取值互不相同。
    public var databaseFileName: String {
        switch self {
        case .local: "LimeBoard-local.store"
        case .developer: "LimeBoard-dev.store"
        case .production: "LimeBoard.store"
        }
    }

    /// 图片目录名。必须跟数据库一起切：`removeOrphans` 按「数据库无引用」删文件，
    /// 两个库共用一个目录时调试构建会删掉正式构建还在引用的封面。
    public var mediaDirectoryName: String {
        switch self {
        case .local: "media-local"
        case .developer: "media-dev"
        case .production: "media"
        }
    }

    /// 账号归属文件名。`local` 返回 `nil`：它不连 CloudKit，不写归属。
    public var accountFileName: String? {
        switch self {
        case .local: nil
        case .developer: "LimeBoard-account-dev.json"
        case .production: "LimeBoard-account.json"
        }
    }

    /// 从启动参数里读配置覆盖，形如 `-syncProfile local`。没写或取值不认识时返回 `nil`。
    ///
    /// 这里只负责解析，不判断构建档位：是否允许覆盖由调用方决定，Release 构建不调用。
    public static func override(in arguments: [String]) -> SyncProfile? {
        guard let index = arguments.firstIndex(of: launchArgument) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else { return nil }
        return SyncProfile(rawValue: arguments[valueIndex])
    }

    /// 解析本次运行使用的配置。
    ///
    /// - Parameters:
    ///   - fallback: 编译条件给出的取值，也是覆盖被禁止时的取值。
    ///   - arguments: 进程的启动参数。
    ///   - allowOverride: 是否允许启动参数覆盖。只有 Debug 构建传 `true`。
    public static func resolve(
        fallback: SyncProfile,
        arguments: [String],
        allowOverride: Bool
    ) -> SyncProfile {
        guard allowOverride else { return fallback }
        return override(in: arguments) ?? fallback
    }
}
