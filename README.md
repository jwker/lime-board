# LimeBoard

iPhone 与 iPad 上的看板应用：空间 → 看板 → 列 → 卡片。卡片带封面、到期日、标签、清单与评论。数据存在本机，可以选择开启 iCloud 同步。

## 运行

需要 Xcode 27 或更新版本（工程按 iOS 27 SDK 建立）。

```bash
open LimeBoard.xcodeproj                            # 选 LimeBoard 运行
swift test --package-path Packages/LimeBoardCore    # 核心包单元测试
```

真机运行要把自己的 Team ID 填进 `configs/Signing.local.xcconfig`：

```
DEVELOPMENT_TEAM = 你的 Team ID
```

iCloud 同步用的是 `iCloud.com.jiangweiku.limeboard`。换到别的开发者账号下构建时，要换成自己的 CloudKit 容器。

## 许可

MIT，见 [LICENSE](LICENSE)。
