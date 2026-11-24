import SwiftUI

/// 整页看一张图。
///
/// 按原始比例放到最大，双指可以继续缩放，放大后能拖动，点任意处关闭。
/// 封面与描述、评论里的图共用这一份，观感一致：白底看图，右上角一个圆形关闭按钮。
public struct ImagePreview: View {
    /// 要看的图。传原图，不要传缩略图：缩略图最长边 600，放大看是糊的。
    private let image: Image
    /// 无障碍标识。封面与附件各用一个，测试按它找预览。
    private let identifier: String
    /// 关掉预览。
    private let onClose: () -> Void

    /// 缩放倍数。最小 1：缩到比「按比例放到最大」更小没有意义。
    @State private var scale: CGFloat = 1
    /// 放大之后的位移。
    @State private var offset: CGSize = .zero

    public init(image: Image, identifier: String, onClose: @escaping () -> Void) {
        self.image = image
        self.identifier = identifier
        self.onClose = onClose
    }

    public var body: some View {
        ZStack {
            // 白底看图，跟详情页的底板一致。
            Palette.detailPage
                .ignoresSafeArea()
            image.resizable()
                .scaledToFit()
                .padding(28)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(gesture)
            VStack {
                HStack {
                    Spacer()
                    SheetCircleButton(systemImage: "xmark", title: "关闭", action: onClose)
                }
                Spacer()
            }
            .padding(16)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
        .accessibilityIdentifier(identifier)
    }

    /// 双指缩放，放大后可以拖动。没放大时拖不动，免得图被拖出屏幕。
    private var gesture: some Gesture {
        SimultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    scale = min(max(value.magnification, 1), 4)
                }
                .onEnded { _ in
                    if scale <= 1 { offset = .zero }
                },
            DragGesture()
                .onChanged { value in
                    guard scale > 1 else { return }
                    offset = value.translation
                }
                .onEnded { _ in
                    if scale <= 1 { offset = .zero }
                }
        )
    }
}
