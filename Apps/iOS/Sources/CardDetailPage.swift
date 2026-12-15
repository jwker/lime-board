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
                CardDetailView(
                    model: detailModel,
                    refreshToken: model.generation,
                    pickCover: {
                        // 选封面：先记下是哪张卡片，选完再写回。
                        coverPickItem = nil
                        showsCoverPicker = true
                    },
                    attachments: attachments
                )
            } else {
                ProgressView()
            }
        }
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
                undoPrompt: undoPrompt,
                onError: { error in model.notices.report(error) }
            )
        }
    }

    /// 存进附件目录时用的能力。界面测试把相册那一步换成一张生成的图。
    private var attachments: MarkdownAttachments {
        MarkdownAttachments(
            store: { data in await storeAttachment(data) },
            pick: stubbedImagePick ? { [SampleImage.makeJPEG()] } : nil
        )
    }

    /// 界面测试用：系统选图界面点不稳（靠模拟器相册里有没有照片），换掉选图那一步。
    private var stubbedImagePick: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-fakeImagePick")
        #else
        false
        #endif
    }

    /// 把编辑器里选的图存进附件目录，并排一次上传。上传失败不影响本机显示。
    ///
    /// 缩放与编码放到后台线程：一张大图要几秒，压在主线程上界面会卡住，连「正在插入图片」都画不出来。
    /// 上传不在这里等：存盘之后立刻返回文件名，传不传得上去不影响本机显示。
    private func storeAttachment(_ data: Data) async -> String? {
        guard let store = model.imageStore else {
            model.notices.report("图片存储打不开，图片没有插入。", title: "插入图片失败")
            return nil
        }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try store.saveOriginal(data, in: .attachments) }
        }.value
        switch result {
        case .success(let stored):
            Task { await model.mediaQueue?.uploadNow(name: stored.name, folder: .attachments) }
            return stored.name
        case .failure(let error):
            model.notices.report(error, title: "插入图片失败")
            return nil
        }
    }

    private func applyCover(from item: PhotosPickerItem, to detailModel: CardDetailModel) async {
        guard let store = model.imageStore else {
            model.notices.report("图片存储打不开，封面没有设置。", title: "设置封面失败")
            coverPickItem = nil
            return
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.notices.report("读不出选中的图片。", title: "设置封面失败")
            coverPickItem = nil
            return
        }
        do {
            let original = try store.saveOriginal(data, in: .covers)
            try store.saveThumbnail(data, name: original.name)
            detailModel.setCover(name: original.name, aspect: .wide)
            // 存好就传，传不传得上去不影响本机使用。
            await model.mediaQueue?.uploadNow(name: original.name, folder: .covers)
        } catch {
            model.notices.report(error, title: "设置封面失败")
            coverPickItem = nil
            return
        }
        coverPickItem = nil
        onCoverChanged()
    }
}
