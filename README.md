# LimeBoard

iPhone、iPad 与 Mac 共用的看板应用。结构是空间 → 看板 → 列 → 卡片，卡片下挂标签、清单与评论。数据存在本机，可以选择开启 iCloud 多设备SYNC。

## 能做什么

- 空间、看板、列、卡片四层结构；卡片带封面、到期日、标签、清单与评论
- 看板背景可选纯色、渐变或图片
- 归档代替删除：空间、看板、列、卡片、标签都能归档，在归档列表里随时恢复
- 卡片跨列拖拽，拖完可以一键撤销
- 看板导出为 JSON
- 可选 iCloud SYNC：同一账号下多设备一致

## 跑起来

需要 Xcode 27.2 或更新版本（工程按 iOS 27.2 / macOS 27.2 SDK 建立）与 Swift 6.4 工具链。

```bash
xcodegen generate          # 生成 Xcode 工程（改过 project.yml 才需要）
open LimeBoard.xcodeproj   # 选 LimeBoard（iOS）或 LimeBoardMac 运行
```

模拟器与 macOS 本地跑不需要签名配置。真机需要自己的 Apple 账号，把 Team ID 填进 `configs/Signing.xcconfig` 的 `DEVELOPMENT_TEAM`。

常用命令：

```bash
swift test --package-path Packages/LimeBoardCore                  # 核心包的单元测试
scripts/run.sh mac                                               # 构建并启动 macOS 版
scripts/run.sh sim "iPad Pro 13-inch (M5)" -seedDemo              # 装到模拟器并启动
scripts/check-sync.sh                                            # 确认当前构建连的是哪个 iCloud 容器
```

## 目录

```
project.yml                 工程定义，Xcode 工程由它生成
Apps/iOS/Sources            iOS 与 iPadOS 应用
Apps/macOS/Sources          macOS 应用
Packages/LimeBoardCore      模型、仓储、图片、导出（不依赖界面）
Packages/LimeBoardSharedUI  设计 token 与共享组件
design/limeboard            图标源资产与渲染结果
docs/                       需求、技术方案与决策记录
```

## 当前状态

数据层（八个实体、排序键、仓储、图片存储、JSON 导出）与 CloudKit SYNC的基础部分已经可用，两端应用能读写数据并渲染看板页。界面还在往完整可用推进，具体范围见 `docs/requirements.md`。

## 文档

- `docs/requirements.md`：功能范围、每层的行为、验收场景
- `docs/tech-design.md`：技术路线、工程结构与各项技术决策
- `docs/cloudkit-sync-design.md`：iCloud 多设备SYNC方案
- `docs/adr/`：架构决策记录，每份说明一个决定的背景与后果
- `GLOSSARY.md`：产品的领域语言，代码与文档里的术语以它为准

## 许可

MIT，见 [LICENSE](LICENSE)。
