import Foundation

/// CloudKit 容器的两套环境。
///
/// 容器里有开发与生产两套互不相通的服务，各自一份数据、一份 schema。环境由
/// 应用 entitlements 里的 `com.apple.developer.icloud-container-environment` 写死，
/// 跟着构建配置走：Debug 构建是开发环境，Release 构建是生产环境。
public nonisolated enum CloudKitEnvironment: String, Sendable {
    case development
    case production

    /// 诊断页显示的中文。
    public var displayText: String {
        switch self {
        case .development: "开发环境"
        case .production: "生产环境"
        }
    }
}

/// SYNC配置：决定这份构建的数据往哪走。
///
/// 三个取值对应三份互不相同的本地状态和两种 CloudKit 环境。CloudKit 容器只有一个
/// （`iCloud.com.jiangweiku.limeboard`），开发与生产是它内部的两套环境。
///
/// 生产配置沿用现有的文件名 `LimeBoard.store`，这样第一次发布带SYNC的版本时
/// 老用户的本地数据原地保留，CloudKit 首次导出会把它上传，不需要写迁移代码。
public nonisolated enum SyncProfile: String, CaseIterable, Codable, Sendable {
    /// 不连 CloudKit，给没有账号的界面开发、预览与自动化测试用。
    case local
    /// 生产容器的 CloudKit 开发环境。Debug 构建用这一档。
    case developer
    /// 生产容器的 CloudKit 生产环境。Release 构建用这一档。
    case production

    /// 唯一的 CloudKit 容器。与 entitlements、开发者门户里的容器名必须一致。
    public static let productionContainerIdentifier = "iCloud.com.jiangweiku.limeboard"

    /// 覆盖配置取值的启动参数。
    public static let launchArgument = "-syncProfile"

    /// 连接的 CloudKit 容器标识。`local` 返回 `nil`，表示不连 CloudKit。
    public var containerIdentifier: String? {
        switch self {
        case .local: nil
        case .developer, .production: Self.productionContainerIdentifier
        }
    }

    /// 这一档连的是容器的哪套环境。`local` 不连云端，没有环境。
    public var environment: CloudKitEnvironment? {
        switch self {
        case .local: nil
        case .developer: .development
        case .production: .production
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

    /// 待上传账本文件名。`local` 返回 `nil`：它不连 CloudKit，账本只放在内存里。
    public var pendingFileName: String? {
        switch self {
        case .local: nil
        case .developer: "LimeBoard-pending-dev.json"
        case .production: "LimeBoard-pending.json"
        }
    }

    /// 从启动参数里读配置覆盖，形如 `-syncProfile local`。没写或取值不认识时返回 `nil`。
    ///
    /// 只认 `local`：CloudKit 环境由 entitlements 写死，跟构建配置绑定，启动参数改不了。
    /// Debug 构建已经在开发环境上，再指定 `developer` 或 `production` 会与 entitlements
    /// 说的环境对不上，所以不认。
    ///
    /// 这里只负责解析，不判断构建档位：是否允许覆盖由调用方决定，Release 构建不调用。
    public static func override(in arguments: [String]) -> SyncProfile? {
        guard let index = arguments.firstIndex(of: launchArgument) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else { return nil }
        guard let parsed = SyncProfile(rawValue: arguments[valueIndex]) else { return nil }
        return parsed == .local ? parsed : nil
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
