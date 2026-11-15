import LimeBoardCore
import SwiftUI

import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 设置页里的「导入导出」一节。
///
/// 上面一个「导入…」，下面列出所有空间，每个空间带一个「导出…」。
/// 导出物是一个文件夹：一份 JSON、每个看板一个 Markdown、一个 images 目录。
public struct SpaceTransferSection: View {
    public var spaces: [SpaceSummary]
    public var transfer: SpaceTransfer
    /// 导入完成后告诉外面一声，让界面刷新。
    public var onImported: (UUID) -> Void

    @State private var isPickingImport = false
    @State private var pendingFolder: URL?
    @State private var preview: SpaceImportPreview?
    @State private var result: SpaceImportResult?
    @State private var errorText: String?
    @State private var exportFolder: URL?
    /// macOS 上导出完成后告诉用户写到哪儿了。
    @State private var exportedTo: String?

    public init(
        spaces: [SpaceSummary],
        transfer: SpaceTransfer,
        onImported: @escaping (UUID) -> Void = { _ in }
    ) {
        self.spaces = spaces
        self.transfer = transfer
        self.onImported = onImported
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isPickingImport = true
            } label: {
                Label("导入…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-import")

            if spaces.isEmpty {
                Text("还没有空间可以导出")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                ForEach(spaces) { space in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(space.name)
                                .font(.callout.weight(.medium))
                            Text("\(space.boardCount) 个看板")
                                .font(.caption)
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: 0)
                        Button {
                            export(space)
                        } label: {
                            Label("导出…", systemImage: "square.and.arrow.up")
                                .font(.callout)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("space-export-\(space.name)")
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $isPickingImport,
            allowedContentTypes: importContentTypes
        ) { result in
            switch result {
            case .success(let url):
                prepareImport(url)
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .sheet(isPresented: Binding(
            get: { exportFolder != nil },
            set: { if !$0 { exportFolder = nil } }
        )) {
            #if os(macOS)
            exportSheet
            #else
            if let exportFolder {
                SpaceExportShareSheet(folder: exportFolder)
            }
            #endif
        }
        .alert("导入预览", isPresented: Binding(
            get: { preview != nil },
            set: { if !$0 { preview = nil } }
        )) {
            Button("导入") { performImport() }
            Button("取消", role: .cancel) { preview = nil; pendingFolder = nil }
        } message: {
            if let preview {
                Text(previewText(preview))
            }
        }
        .alert("导入完成", isPresented: Binding(
            get: { result != nil },
            set: { if !$0 { result = nil } }
        )) {
            Button("好") { result = nil }
        } message: {
            if let result {
                Text(resultText(result))
            }
        }
        .alert("出错了", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好") { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .alert("已导出", isPresented: Binding(
            get: { exportedTo != nil },
            set: { if !$0 { exportedTo = nil } }
        )) {
            Button("好") { exportedTo = nil }
        } message: {
            Text(exportedTo ?? "")
        }
    }

    private var importContentTypes: [UTType] {
        #if os(macOS)
        [.folder, .json]
        #else
        [.folder, .json]
        #endif
    }

    // MARK: - 导入

    /// 读完文件先给一份摘要，确认了再导。
    private func prepareImport(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            pendingFolder = url
            preview = try transfer.inspect(folder: url)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func performImport() {
        guard let folder = pendingFolder else { return }
        preview = nil
        pendingFolder = nil
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let outcome = try transfer.importSpace(from: folder)
            result = outcome
            onImported(outcome.spaceID)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func previewText(_ preview: SpaceImportPreview) -> String {
        var lines = ["空间：\(preview.spaceName)", "看板：\(preview.boardCount) 个", "卡片：\(preview.cardCount) 张"]
        if preview.missingImages.isEmpty {
            lines.append("图片齐全")
        } else {
            lines.append("缺 \(preview.missingImages.count) 张图片，导入后这些封面会留空")
        }
        return lines.joined(separator: "\n")
    }

    private func resultText(_ result: SpaceImportResult) -> String {
        var lines = [
            "已导入到空间「\(result.spaceName)」",
            "看板：\(result.importedBoards) 个，卡片：\(result.importedCards) 张"
        ]
        if !result.missingImages.isEmpty {
            lines.append("缺 \(result.missingImages.count) 张图片：\(result.missingImages.joined(separator: "、"))")
        }
        for failure in result.failedBoards {
            lines.append("「\(failure.boardName)」没导进去：\(failure.reason)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 导出

    /// 导出：macOS 上选个位置，iOS 上先写到临时目录再交给分享面板。
    private func export(_ space: SpaceSummary) {
        do {
            let payload = try transfer.exportSpace(space.id)
            #if os(macOS)
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "导出到这里"
            panel.message = "选一个文件夹，导出的内容会放进去。"
            guard panel.runModal() == .OK, let directory = panel.url else { return }
            let folder = try transfer.write(payload, into: directory)
            exportedTo = "已导出到 \(folder.lastPathComponent)"
            #else
            let folder = try transfer.write(payload, into: FileManager.default.temporaryDirectory)
            exportFolder = folder
            #endif
        } catch {
            errorText = error.localizedDescription
        }
    }

    #if os(macOS)
    private var exportSheet: some View {
        VStack(spacing: 0) {
            SheetTopBar(title: "导出") {
                SheetCircleButton(systemImage: "xmark", title: "关闭") { exportFolder = nil }
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("文件夹已经写好，可以拷到别的地方，或者用「显示在访达」打开。")
                    .font(.callout)
                    .foregroundStyle(Palette.secondaryText)
                if let exportFolder {
                    Text(exportFolder.path)
                        .font(.caption)
                        .foregroundStyle(Palette.secondaryText)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("显示在访达") {
                        if let exportFolder {
                            NSWorkspace.shared.activateFileViewerSelecting([exportFolder])
                        }
                    }
                    Spacer()
                }
            }
            .padding(20)
        }
        .frame(minWidth: 420, idealWidth: 520)
    }
    #endif
}

#if !os(macOS)
/// iOS 上把导出的文件夹交给分享面板。文件夹会被系统打包成一份，接收方展开就是那个目录。
struct SpaceExportShareSheet: UIViewControllerRepresentable {
    let folder: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [folder], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
