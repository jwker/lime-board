import PhotosUI
import LimeBoardCore
import LimeBoardSharedUI
import SwiftUI

/// 卡片详情页：导航栈里的一页，不是弹窗。
///
/// 详情模型在这里常驻：页面每次重绘都会重建视图，临时构造的模型会把没提交的
/// 标题与描述冲掉。撤销提示沿用看板页的那一个，所以归档卡片后回到看板页仍能撤销。
struct CardDetailPage: View {
    let cardID: UUID
    let undoPrompt: UndoPrompt?
    /// 封面改完告诉看板页刷新一次。
    let onCoverChanged: () -> Void

    @Environment(AppModel.self) private var model
    @State private var detailModel: CardDetailModel?
    @State private var coverPickItem: PhotosPickerItem?
    @State private var showsCoverPicker = false

    var body: some View {
        Group {
            if let detailModel {
                CardDetailView(model: detailModel, refreshToken: model.generation) {
                    // 选封面：先记下是哪张卡片，选完再写回。
                    coverPickItem = nil
                    showsCoverPicker = true
                }
            } else {
                ProgressView()
            }
        }
        .toolbar(.visible, for: .navigationBar)
        .photosPicker(isPresented: $showsCoverPicker, selection: $coverPickItem, matching: .images)
        .onChange(of: coverPickItem) { _, item in
            guard let item, let detailModel else { return }
            Task { await applyCover(from: item, to: detailModel) }
        }
        .task {
            guard detailModel == nil,
                  let repository = model.repository else { return }
            detailModel = CardDetailModel(
                cardID: cardID,
                repository: repository,
                images: model.images,
                undoPrompt: undoPrompt
            )
        }
    }

    private func applyCover(from item: PhotosPickerItem, to detailModel: CardDetailModel) async {
        guard let store = model.imageStore,
              let data = try? await item.loadTransferable(type: Data.self) else { return }
        if let original = try? store.saveOriginal(data, in: .covers) {
            try? store.saveThumbnail(data, name: original.name)
            detailModel.setCover(name: original.name, aspect: .wide)
            // 存好就传，传不传得上去不影响本机使用。
            await model.mediaQueue?.uploadNow(name: original.name, folder: .covers)
        }
        coverPickItem = nil
        onCoverChanged()
    }
}
