import LimeBoardCore
import SwiftUI
import UniformTypeIdentifiers

import UIKit

/// 设置页里的「导入」一节。
///
/// 导入是应用级动作：挑一个导出文件夹，在本机新建一个空间。
/// 导出在空间自己的菜单里，不在这里。
public struct SpaceImportSection: View {
    public var transfer: SpaceTransfer
    /// 导入完成后告诉外面一声，让界面刷新。
    public var onImported: (UUID) -> Void

    @State private var isPickingFolder = false
    @State private var pendingFolder: URL?
    @State private var preview: SpaceImportPreview?
    @State private var result: SpaceImportResult?
    @State private var errorText: String?

    public init(transfer: SpaceTransfer, onImported: @escaping (UUID) -> Void = { _ in }) {
        self.transfer = transfer
        self.onImported = onImported
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isPickingFolder = true
            } label: {
                Label("导入…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-import")

            Text("选一个导出的文件夹，它会在本机变成一个新空间。")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
        }
        .fileImporter(
            isPresented: $isPickingFolder,
            allowedContentTypes: [.folder, .json]
        ) { result in
            switch result {
            case .success(let url):
                prepareImport(url)
            case .failure(let error):
                errorText = error.localizedDescription
            }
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
            if let spaceID = outcome.spaceID {
                onImported(spaceID)
            }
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
        var lines: [String] = []
        if result.spaceID != nil {
            lines.append("已导入到空间「\(result.spaceName)」")
        } else {
            lines.append("没有看板能导入，未创建空间「\(result.spaceName)」")
        }
        lines.append("看板：\(result.importedBoards) 个，卡片：\(result.importedCards) 张")
        if !result.missingImages.isEmpty {
            lines.append("缺 \(result.missingImages.count) 张图片：\(result.missingImages.joined(separator: "、"))")
        }
        for failure in result.failedBoards {
            lines.append("「\(failure.boardName)」没导进去：\(failure.reason)")
        }
        return lines.joined(separator: "\n")
    }
}
