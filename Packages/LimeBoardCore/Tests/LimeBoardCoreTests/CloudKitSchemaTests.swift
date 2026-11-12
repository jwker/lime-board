import Foundation
import SwiftData
import Testing
@testable import LimeBoardCore

/// CloudKit 的模型约束检查。
///
/// 这些约束来自 Core Data 内置的 CloudKit 模型校验器（`PFCloudKitModelValidator`）。
/// 校验器在加载带 CloudKit 配置的 store 时运行，模型不合规会让 store 加载失败，
/// 并在错误里列出违反的约束。
///
/// 这组测试用 `Schema` 的公开接口逐条检查那些约束，不必依赖真机与 iCloud 账号。
///
/// 一条说明：校验器本身可以用一个带 CloudKit 私有库配置的 `ModelConfiguration`
/// 打开本地 store 来触发，不需要 entitlement，也不需要 iCloud 账号。但它不能放在
/// 这组测试里——容器一建立就起了 CloudKit 的后台机制，在 `swift test` 的测试宿主里
/// 与其它测试并行时会互相干扰，表现为随机的进程中止（崩溃点在 SQLite 事务、
/// `ProcessInfo` 等无关位置）。所以这里只做逐条检查：
/// `Schema.Relationship.isOptional` 与校验器判定「关系必须可选」用的是同一个标志，
/// 非可选集合声明（`[T] = []`）在这里读出来是 `false`，可选集合声明（`[T]? = []`）
/// 读出来是 `true`。
@Suite("CloudKit 模型约束")
struct CloudKitSchemaTests {

    /// 一条违反的约束。
    struct Violation: CustomStringConvertible {
        var subject: String
        var reason: String
        var description: String { "\(subject)：\(reason)" }
    }

    /// 逐条检查 schema 的公开属性，列出违反的约束。
    ///
    /// 用 schema 的公开接口做检查，好处是能定位到具体哪个关系、哪个属性违反了哪条约束，
    /// 不会像整体校验那样只给出「库加载失败」。
    static func violations(in schema: Schema) -> [Violation] {
        var result: [Violation] = []
        for entity in schema.entities {
            for property in entity.properties {
                if let relationship = property as? Schema.Relationship {
                    let subject = "\(entity.name).\(relationship.name)"
                    // 关系必须可选。to-many 关系声明成非可选数组 `[T]` 时，
                    // Core Data 会认为该关系不可选，CloudKit 拒绝加载整个库。
                    if !relationship.isOptional {
                        result.append(Violation(subject: subject, reason: "关系必须声明为可选"))
                    }
                    // 每个关系都要有反向关系，否则 CloudKit 无法确定记录之间的父子方向。
                    if relationship.inverseKeyPath == nil {
                        result.append(Violation(subject: subject, reason: "缺少反向关系"))
                    }
                    // CloudKit 不支持 `deny` 删除规则，删除会因缺少对应动作而失败。
                    if relationship.deleteRule == .deny {
                        result.append(Violation(subject: subject, reason: "不能使用 deny 删除规则"))
                    }
                } else if let attribute = property as? Schema.Attribute {
                    // 属性要么可选，要么有默认值。新增字段若两者都没有，
                    // 旧记录无法迁移，CloudKit SYNC会失败。
                    if !attribute.isOptional && attribute.defaultValue == nil {
                        result.append(
                            Violation(
                                subject: "\(entity.name).\(attribute.name)",
                                reason: "非可选又没有默认值"
                            )
                        )
                    }
                }
            }
            // CloudKit 不支持唯一约束。`id` 字段只是普通属性，不加 `@Attribute(.unique)`。
            if !entity.uniquenessConstraints.isEmpty {
                result.append(Violation(subject: entity.name, reason: "不应有唯一约束"))
            }
        }
        return result
    }

    @Test("模型满足 CloudKit 的全部约束")
    func passesCloudKitValidation() {
        let violations = Self.violations(in: ModelContainerFactory.schema)
        if violations.isEmpty { return }
        let detail = violations.map { "  \($0)" }.joined(separator: "\n")
        Issue.record("模型违反 CloudKit 约束：\n\(detail)")
    }

    /// 关系必须是可选的。to-many 关系声明成非可选数组 `[T]` 时，
    /// Core Data 会认为该关系不可选，CloudKit 拒绝加载整个库。
    @Test("所有关系都是可选的")
    func allRelationshipsOptional() {
        for entity in ModelContainerFactory.schema.entities {
            for property in entity.properties {
                guard let relationship = property as? Schema.Relationship else { continue }
                #expect(
                    relationship.isOptional,
                    "\(entity.name).\(relationship.name) 必须声明为可选"
                )
            }
        }
    }

    /// 每个关系都要有反向关系，否则 CloudKit 无法确定记录之间的父子方向。
    @Test("所有关系都有反向关系")
    func allRelationshipsHaveInverse() {
        for entity in ModelContainerFactory.schema.entities {
            for property in entity.properties {
                guard let relationship = property as? Schema.Relationship else { continue }
                #expect(
                    relationship.inverseKeyPath != nil,
                    "\(entity.name).\(relationship.name) 缺少反向关系"
                )
            }
        }
    }

    /// CloudKit 不支持 `deny` 删除规则，删除会因缺少对应动作而失败。
    @Test("删除规则不使用 deny")
    func noDenyDeleteRule() {
        for entity in ModelContainerFactory.schema.entities {
            for property in entity.properties {
                guard let relationship = property as? Schema.Relationship else { continue }
                #expect(
                    relationship.deleteRule != .deny,
                    "\(entity.name).\(relationship.name) 不能使用 deny 删除规则"
                )
            }
        }
    }

    /// 属性要么可选，要么有默认值。
    /// 新增字段若两者都没有，旧记录无法迁移，CloudKit SYNC会失败。
    @Test("非可选属性都有默认值")
    func nonOptionalAttributesHaveDefaults() {
        for entity in ModelContainerFactory.schema.entities {
            for property in entity.properties {
                guard let attribute = property as? Schema.Attribute else { continue }
                if attribute.isOptional { continue }
                #expect(
                    attribute.defaultValue != nil,
                    "\(entity.name).\(attribute.name) 非可选又没有默认值"
                )
            }
        }
    }

    /// 第六条：数据库文件名、图片目录名与SYNC配置的对应关系正确，三个配置互不相同。
    ///
    /// 前五条检查模型本身，这一条检查「哪份数据往哪走」——配置写错时，调试构建会读到
    /// 正式数据，而这种错误不会让模型校验失败。
    @Test("SYNC配置与本地文件名一一对应")
    func syncProfileMatchesLocalFiles() throws {
        let base = URL(filePath: "/tmp/limeboard-schema-check", directoryHint: .isDirectory)
        let databases = SyncProfile.allCases.map { ModelContainerFactory.storeURL(for: $0, in: base).lastPathComponent }
        let media = SyncProfile.allCases.map { ImageStore.root(for: $0, in: base).lastPathComponent }
        let accounts = SyncProfile.allCases.map(\.accountFileName)

        #expect(Set(databases).count == SyncProfile.allCases.count)
        #expect(Set(media).count == SyncProfile.allCases.count)
        for profile in SyncProfile.allCases {
            #expect(ModelContainerFactory.storeURL(for: profile, in: base).lastPathComponent == profile.databaseFileName)
            #expect(ImageStore.root(for: profile, in: base).lastPathComponent == profile.mediaDirectoryName)
        }
        #expect(accounts[SyncProfile.allCases.firstIndex(of: .local)!] == nil)
        #expect(Set(accounts.compactMap { $0 }).count == SyncProfile.allCases.count - 1)
    }

    /// CloudKit 不支持唯一约束。`id` 字段只是普通属性，不加 `@Attribute(.unique)`。
    @Test("没有唯一约束")
    func noUniqueConstraints() {
        for entity in ModelContainerFactory.schema.entities {
            #expect(
                entity.uniquenessConstraints.isEmpty,
                "\(entity.name) 不应有唯一约束"
            )
        }
    }
}
