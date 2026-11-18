import Foundation

/// 演示数据。只用于预览、截图与冒烟测试，生产路径不会调用它。
/// 已有数据时直接返回，可以反复调用。
public enum DemoSeeder {
    /// `imageStore` 不为空时，顺便给看板设置一张背景图、给第一张卡片设置封面，
    /// 用来验证图片通路（降采样、模糊底图、封面缩略图）。
    @discardableResult
    @MainActor
    public static func seed(
        into repository: SwiftDataBoardRepository,
        imageStore: ImageStore? = nil,
        archiveOneCard: Bool = false,
        now: Date = .now
    ) throws -> Bool {
        guard try repository.spaceList().isEmpty else { return false }

        let spaceID = try repository.createSpace(name: "工作")
        let boardID = try repository.createBoard(
            name: "产品看板",
            in: spaceID,
            background: .gradient("meadow")
        )
        let todoID = try repository.createColumn(name: "要做", in: boardID)
        let doingID = try repository.createColumn(name: "进行中", in: boardID)
        let doneID = try repository.createColumn(name: "完成", in: boardID)
        try repository.toggleStar(boardID)

        let urgent = try repository.createLabel(in: boardID, colorHex: "#C0559A", name: "紧急")
        let design = try repository.createLabel(in: boardID, colorHex: "#2AA3C0", name: "设计")
        let research = try repository.createLabel(in: boardID, colorHex: "#C08A2E", name: "调研")

        let firstCardID = try repository.createCard(title: "整理卡片详情页的字段", in: doingID)
        try repository.toggleLabel(urgent, on: firstCardID)
        try repository.toggleLabel(design, on: firstCardID)
        try repository.setDueDate(now.addingTimeInterval(3 * 24 * 3600), of: firstCardID)
        let checklist = try repository.createChecklist(in: firstCardID, title: "拆分")
        _ = try repository.addItem(to: checklist, text: "封面")
        let secondItem = try repository.addItem(to: checklist, text: "标签色条")
        try repository.toggleItem(secondItem)
        _ = try repository.addComment(to: firstCardID, body: "先定色条宽度规则")
        try repository.setNotes("""
        ## 待办

        - [x] 封面改用圆角
        - [ ] 标签色条宽度等视觉稿
        - [ ] 列表项的拖动反馈

        宽度确认后回填，详见 [设计稿](https://example.com)。

        > 视觉稿的条宽是 40 点。
        """, of: firstCardID)

        let secondCardID = try repository.createCard(title: "看板背景的模糊底图", in: doingID)
        try repository.toggleLabel(design, on: secondCardID)
        try repository.toggleLabel(research, on: secondCardID)
        try repository.toggleLabel(urgent, on: secondCardID)

        let thirdCardID = try repository.createCard(title: "空间与看板的分组首页", in: doneID)
        try repository.toggleCompleted(thirdCardID)
        try repository.setDueDate(now.addingTimeInterval(-2 * 24 * 3600), of: thirdCardID)

        _ = try repository.createCard(title: "归档列表的入口位置", in: doneID)

        // 第一列也放两张，方便截图时不用翻页就能看到卡片正面。
        let denseA = try repository.createCard(title: "把「最近查看」的分区补上", in: todoID)
        try repository.toggleLabel(research, on: denseA)
        try repository.setDueDate(now.addingTimeInterval(8 * 24 * 3600), of: denseA)
        let denseB = try repository.createCard(title: "导出 JSON 的字段顺序", in: todoID)
        try repository.toggleLabel(urgent, on: denseB)
        try repository.toggleLabel(design, on: denseB)
        try repository.toggleLabel(research, on: denseB)
        _ = try repository.createCard(title: "拖动时的手势优先级", in: doneID)

        if let imageStore {
            let data = SampleImage.makeJPEG()

            let background = try imageStore.saveOriginal(data, in: .backgrounds)
            try imageStore.saveBlurredBackground(data, name: background.name)
            try repository.setBackground(.image(background.name), for: boardID)

            let cover = try imageStore.saveOriginal(data, in: .covers)
            try imageStore.saveThumbnail(data, name: cover.name)
            try repository.setCover(cover.name, aspect: .wide, of: firstCardID)
        }
        // 截图与测试用：留一张归档卡片，好验证归档列表与恢复。
        if archiveOneCard, let victim = try repository.cards(inColumn: doneID).first {
            try repository.archiveCard(victim.id)
        }
        return true
    }

}
