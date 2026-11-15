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
/// macOS 用侧边栏加详情的两栏：左边选分组，右边看这一组的信息。
/// iOS 保持列表形态。
public struct SyncDiagnosticsView: View {
    public let diagnostics: SyncDiagnostics
    public let onRefresh: (@MainActor () -> Void)?
    public let statusText: String
    public let statusSource: String
    /// 图片同步的状态：还有多少张没传上去、上次为什么失败。
    public let mediaStatus: String?

    public init(
        diagnostics: SyncDiagnostics,
        statusText: String = "",
        statusSource: String = "",
        mediaStatus: String? = nil,
        onRefresh: (@MainActor () -> Void)? = nil
    ) {
        self.diagnostics = diagnostics
        self.statusText = statusText
        self.statusSource = statusSource
        self.mediaStatus = mediaStatus
        self.onRefresh = onRefresh
    }

    /// 分组与取值。两种形态共用这份数据。
    public var sections: [DiagnosticsSection] {
        var result: [DiagnosticsSection] = []

        var status: [DiagnosticsFact] = [
            DiagnosticsFact(label: "当前", value: statusText.isEmpty ? "—" : statusText),
            DiagnosticsFact(label: "来源", value: statusSource.isEmpty ? "—" : statusSource)
        ]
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
        } else {
            ownership.append(DiagnosticsFact(label: "记录", value: "尚未记录"))
        }
        if let file = diagnostics.accountFileURL {
            ownership.append(DiagnosticsFact(label: "文件", value: file.path, isMonospaced: true))
        }
        result.append(DiagnosticsSection(title: "账号归属", facts: ownership))

        return result
    }

    public var body: some View {
        #if os(macOS)
        DiagnosticsSidebarLayout(sections: sections)
        #else
        List {
            Section("同步状态") {
                row("当前", statusText.isEmpty ? "—" : statusText)
                row("来源", statusSource.isEmpty ? "—" : statusSource)
                if let mediaStatus, !mediaStatus.isEmpty {
                    row("图片", mediaStatus)
                }
            }

            Section("同步配置") {
                row("配置", diagnostics.profile.rawValue)
                row("容器", diagnostics.containerIdentifier ?? "无")
                row("环境", diagnostics.environmentNote)
                row("账号", diagnostics.accountStatus.displayText)
            }

            Section("本机数据") {
                row("数据库", diagnostics.databasePath)
                row("大小", diagnostics.databaseSizeText)
                row("图片目录", diagnostics.mediaPath)
                row("图片占用", diagnostics.mediaSizeText)
            }

            Section("账号归属") {
                if let recorded = diagnostics.recordedAccountID {
                    row("记录", recorded)
                } else {
                    Text("尚未记录")
                        .foregroundStyle(.secondary)
                }
                if let file = diagnostics.accountFileURL {
                    row("文件", file.path)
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
        .toolbar {
            if let onRefresh {
                ToolbarItem(placement: .primaryAction) {
                    Button("刷新", systemImage: "arrow.clockwise") { onRefresh() }
                }
            }
        }
        #endif
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

#if os(macOS)
/// 侧边栏加详情的两栏布局：左边选分组，右边看这一组的信息。
struct DiagnosticsSidebarLayout: View {
    let sections: [DiagnosticsSection]
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(sections) { section in
                    Text(section.title).tag(section.title)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 170)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let current = current {
                        Text(current.title)
                            .font(.title3.weight(.semibold))
                            .padding(.bottom, 14)
                        ForEach(Array(current.facts.enumerated()), id: \.element.id) { index, fact in
                            if index > 0 { Divider().opacity(0.4) }
                            factRow(fact)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            }
        }
        .onAppear { selection = sections.first?.title }
    }

    private var current: DiagnosticsSection? {
        let title = selection ?? sections.first?.title
        return sections.first { $0.title == title } ?? sections.first
    }

    private func factRow(_ fact: DiagnosticsFact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(fact.label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(fact.value)
                .font(fact.isMonospaced ? .callout.monospaced() : .callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
    }
}
#endif
