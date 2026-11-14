import LimeBoardCore
import SwiftUI

/// 看板背景选择器：渐变色板、纯色色板、图片入口。
public struct BackgroundPickerView: View {
    public var current: BoardBackground
    public var onSelect: (BoardBackground) -> Void
    public var onPickImage: () -> Void

    @Environment(\.dismiss) private var dismiss

    public init(
        current: BoardBackground,
        onSelect: @escaping (BoardBackground) -> Void,
        onPickImage: @escaping () -> Void
    ) {
        self.current = current
        self.onSelect = onSelect
        self.onPickImage = onPickImage
    }

    public var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            SheetTopBar(title: "背景") {
                SheetCircleButton(systemImage: "xmark", title: "关闭") { dismiss() }
            }
            Divider()
            picker
        }
        #else
        NavigationStack {
            picker
                .navigationTitle("背景")
                .sheetCloseButton("完成") { dismiss() }
        }
        #endif
    }

    private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                gradients
                solids
                imageEntry
            }
            .padding(16)
        }
    }

    private var gradients: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("渐变").font(.subheadline.weight(.medium))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(BackgroundCatalog.gradients) { preset in
                    Button {
                        onSelect(.gradient(preset.id))
                    } label: {
                        BackgroundCatalog.linearGradient(for: preset.id)
                            .frame(height: 64)
                            .overlay(alignment: .bottomLeading) {
                                Text(preset.name)
                                    .font(.caption2)
                                    .foregroundStyle(.white)
                                    .padding(6)
                            }
                            .overlay {
                                if isSelected(.gradient(preset.id)) {
                                    RoundedRectangle(cornerRadius: Metrics.corner)
                                        .strokeBorder(Color.primary, lineWidth: 3)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("bg-gradient-\(preset.id)")
                }
            }
        }
    }

    private var solids: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("纯色").font(.subheadline.weight(.medium))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                ForEach(BackgroundCatalog.solids, id: \.self) { hex in
                    Button {
                        onSelect(.solid(hex))
                    } label: {
                        RoundedRectangle(cornerRadius: Metrics.corner)
                            .fill(Color(hex: hex))
                            .frame(height: 44)
                            .overlay {
                                if isSelected(.solid(hex)) {
                                    RoundedRectangle(cornerRadius: Metrics.corner)
                                        .strokeBorder(Color.primary, lineWidth: 3)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("bg-solid-\(hex)")
                }
            }
        }
    }

    private var imageEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("图片").font(.subheadline.weight(.medium))
            HStack(spacing: 10) {
                Button {
                    onPickImage()
                } label: {
                    Label("从相册或文件选择", systemImage: "photo")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Palette.columnSurface, in: RoundedRectangle(cornerRadius: Metrics.corner))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bg-pick-image")

                if current.kind == .image {
                    Button("移除", role: .destructive) {
                        onSelect(.defaultSolid)
                    }
                    .font(.footnote)
                }
            }
        }
    }

    private func isSelected(_ background: BoardBackground) -> Bool {
        switch (current.kind, background.kind) {
        case (.gradient, .gradient):
            return current.gradientID == background.gradientID
        case (.solid, .solid):
            return current.colorHex?.uppercased() == background.colorHex?.uppercased()
        default:
            return false
        }
    }
}
