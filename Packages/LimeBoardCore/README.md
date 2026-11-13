# LimeBoardCore

看板应用的业务核心：八个 SwiftData 实体、排序键、仓储、图片存储与导出。不依赖任何界面框架，iOS 与 macOS 共用。

## 目录

```
Sources/LimeBoardCore/
├── Models/        实体定义、数据结构与上限常量
├── Ordering/      排序键
├── Persistence/   模型容器、仓储协议与 SwiftData 实现
├── Media/         图片降采样、模糊与文件存储
├── Export/        JSON 导出结构
├── Undo/          撤销中心：记住一个待撤销动作并负责恢复
└── Support/       文字对比度计算
Tests/LimeBoardCoreTests/
```

## 构建与测试

```bash
swift build
swift test
```

在 iOS 模拟器上验证编译：

```bash
swift build --triple arm64-apple-ios27.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

## 使用方式

```swift
let profile = SyncProfile.production
let container = try ModelContainerFactory.persistent(for: profile)
let repository = SwiftDataBoardRepository(container: container)

let spaceID = try repository.createSpace(name: "工作")
let boardID = try repository.createBoard(name: "看板", in: spaceID, background: .gradient("aurora"))
let columnID = try repository.createColumn(name: "要做", in: boardID)
let cardID = try repository.createCard(title: "写文档", in: columnID)

let move = try repository.moveCard(cardID, to: anotherColumnID, at: 0)
// 撤销：把原位置原样传回去
_ = try repository.moveCard(move.cardID, to: move.sourceColumnID!, at: move.sourceIndex)
```

测试里用 `ModelContainerFactory.inMemory()`，每个测试一个独立的容器。

## 几条必须遵守的约定

- 仓储必须持有 `ModelContainer`。只存 `ModelContext` 会在容器释放后崩溃，测试里有一条回归用例覆盖这一点。
- 视图不接触 `ModelContext`，只通过仓储读写；仓储返回的都是值类型快照。
- 所有对象只归档不删除，通过 `archivedAt` 表达；例外是评论、清单与清单条目，它们可以直接删除。
- 图片文件放 Application Support/media，库里只存文件名；文件名是内容哈希，重复选中同一张图不会占两份空间。
- 时间来源可注入（`clock:`），生产代码用当前时间，测试用固定时间。
- `Package.swift` 里开启了 `defaultIsolation(MainActor.self)`，默认运行在主线程；需要后台的工作显式标注。

## 撤销中心

`UndoCenter` 只保留一个待撤销动作，负责它的生存期与恢复：

```swift
let center = UndoCenter(repository: repository)
center.register(.archive(ObjectRef(.board, boardID), name: "产品看板"))

switch center.undo() {
case .restored:
    break
case .failed(let failure):
    print(failure.message)   // 例如「无法撤销：原列已归档」
}
```

动作只有两类：跨列拖拽（`.move(CardMove)`）与归档（`.archive(ObjectRef, name:)`）。注册新动作会替换旧动作并重置计时，撤销之后立即清空。生存期默认 5 秒，时间来源与生存期都可以注入，测试不靠真实等待。

`remaining` 给出当前动作还剩多久过期，界面用它安排收起提示条的计时，不用自己记一份生存期。
