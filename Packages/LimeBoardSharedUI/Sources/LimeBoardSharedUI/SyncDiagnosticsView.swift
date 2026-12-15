import LimeBoardCore
import SwiftUI

/// 诊断页的一条信息：左边是名称，右边是取值。
public struct DiagnosticsFact: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public var label: String
    public var value: String
    /// 路径、标识这类取值用等宽字体，一眼能看出是路径不是句子。
    public var isMonospaced: Bool

    public init(label: String, value: String, isMonospaced: Bool = false) {
        self.label = label
        self.value = value
        self.isMonospaced = isMonospaced
    }
}

/// 诊断页的一组信息。
public struct DiagnosticsSection: Identifiable, Hashable, Sendable {
    public var id: String { title }
    public var title: String
    public var facts: [DiagnosticsFact]

    public init(title: String, facts: [DiagnosticsFact]) {
        self.title = title
        self.facts = facts
    }
}

/// 同步诊断：只读页面，显示当前构建连的是哪份数据、账号状态与归属。
///
/// 不放任何用户内容——看板名、卡片标题、评论都不出现在这里。
///
/// 侧边栏加详情的两栏：左边选分组，右边看这一组的信息。
/// iOS 保持列表形态。
public struct SyncDiagnosticsView: View {
    public let diagnostics: SyncDiagnostics
    public let statusText: String
    public let statusSource: String
    /// 待上传的对象个数与最近一次成功上传的时间。
    public let pendingText: String?
    public let lastUploadText: String?
    /// 最近一次失败的原因，带时间。
    public let failureText: String?
    /// 图片同步的状态：还有多少张没传上去、上次为什么失败。
    public let mediaStatus: String?

    public init(
        diagnostics: SyncDiagnostics,
        statusText: String = "",
        statusSource: String = "",
        pendingText: String? = nil,
        lastUploadText: String? = nil,
        failureText: String? = nil,
        mediaStatus: String? = nil
    ) {
        self.diagnostics = diagnostics
        self.statusText = statusText
        self.statusSource = statusSource
        self.pendingText = pendingText
        self.lastUploadText = lastUploadText
        self.failureText = failureText
        self.mediaStatus = mediaStatus
    }

    /// 分组与取值。两种形态共用这份数据。
    public var sections: [DiagnosticsSection] {
        var result: [DiagnosticsSection] = []

        var status: [DiagnosticsFact] = [
            DiagnosticsFact(label: "当前", value: statusText.isEmpty ? "—" : statusText),
            DiagnosticsFact(label: "来源", value: statusSource.isEmpty ? "—" : statusSource)
        ]
        if let pendingText, !pendingText.isEmpty {
            status.append(DiagnosticsFact(label: "待上传", value: pendingText))
        }
        if let lastUploadText, !lastUploadText.isEmpty {
            status.append(DiagnosticsFact(label: "上次上传", value: lastUploadText))
        }
        if let failureText, !failureText.isEmpty {
            status.append(DiagnosticsFact(label: "上次失败", value: failureText))
        }
        if let mediaStatus, !mediaStatus.isEmpty {
            status.append(DiagnosticsFact(label: "图片", value: mediaStatus))
        }
        result.append(DiagnosticsSection(title: "同步状态", facts: status))

        result.append(DiagnosticsSection(title: "同步配置", facts: [
            DiagnosticsFact(label: "配置", value: diagnostics.profile.rawValue, isMonospaced: true),
            DiagnosticsFact(label: "容器", value: diagnostics.containerIdentifier ?? "无", isMonospaced: true),
            DiagnosticsFact(label: "环境", value: diagnostics.environmentNote),
            DiagnosticsFact(label: "账号", value: diagnostics.accountStatus.displayText)
        ]))

        result.append(DiagnosticsSection(title: "本机数据", facts: [
            DiagnosticsFact(label: "数据库", value: diagnostics.databasePath, isMonospaced: true),
            DiagnosticsFact(label: "大小", value: diagnostics.databaseSizeText, isMonospaced: true),
            DiagnosticsFact(label: "图片目录", value: diagnostics.mediaPath, isMonospaced: true),
            DiagnosticsFact(label: "图片占用", value: diagnostics.mediaSizeText, isMonospaced: true)
        ]))

        var ownership: [DiagnosticsFact] = []
        if let recorded = diagnostics.recordedAccountID {
            ownership.append(DiagnosticsFact(label: "记录", value: recorded, isMonospaced: true))
        } else if diagnostics.accountOwnershipUnreadable {
            ownership.append(DiagnosticsFact(label: "记录", value: "归属文件读不出来，本次不会覆盖"))
        } else {
            ownership.append(DiagnosticsFact(label: "记录", value: "尚未记录"))
        }
        if let file = diagnostics.accountFileURL {
            ownership.append(DiagnosticsFact(label: "文件", value: file.path, isMonospaced: true))
        }
        if let backup = diagnostics.latestBackupPath {
            ownership.append(DiagnosticsFact(label: "旧整库副本", value: backup, isMonospaced: true))
        } else {
            ownership.append(DiagnosticsFact(label: "旧整库副本", value: "还没有"))
        }
        result.append(DiagnosticsSection(title: "账号归属", facts: ownership))

        var backups: [DiagnosticsFact] = []
        if let date = diagnostics.latestCompleteBackupAt {
            let time = Self.backupDateFormatter.string(from: date)
            let kind = diagnostics.latestCompleteBackupKind?.displayText ?? "本机备份"
            backups.append(DiagnosticsFact(label: "最新完整备份", value: "\(time)（\(kind)）", isMonospaced: true))
        } else {
            backups.append(DiagnosticsFact(label: "最新完整备份", value: "还没有"))
        }
        if let failure = diagnostics.backupFailureText, !failure.isEmpty {
            backups.append(DiagnosticsFact(label: "最近失败", value: failure))
        }
        backups.append(DiagnosticsFact(label: "说明", value: "CloudKit 同步不是本机备份；本机备份随应用卸载一起消失"))
        result.append(DiagnosticsSection(title: "本机备份", facts: backups))

        return result
    }

    static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    public var body: some View {
        List {
            // 分组与取值都来自 `sections`：界面上看到的和这份数据只有一处定义。
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.facts) { fact in
                        LabeledContent(fact.label) {
                            Text(fact.value)
                                .monospaced(fact.isMonospaced)
                        }
                        .textSelection(.enabled)
                    }
                }
            }
            Section {
                Text("CloudKit 环境由签名描述文件决定，运行时代码读不到，所以这里只说明来源，不显示猜测值。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("同步诊断")
        .navigationBarTitleDisplayMode(.inline)
    }
}

