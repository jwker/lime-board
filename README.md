# 看板应用（LimeBoard）

iPhone、iPad 与 Mac 共用的看板应用。结构是空间 → 看板 → 列 → 卡片，卡片下挂标签、清单与评论。看板可以设置纯色、渐变或图片背景，卡片可以设置封面。

功能范围见 `docs/requirements.md`，技术方案见 `docs/tech-design.md`，云SYNC方案见 `docs/cloudkit-sync-design.md`，文档评审记录见 `docs/docs-review.md`。

## 环境要求

- Xcode 27.2 或更新版本（工程按 iOS 27.2 / macOS 27.2 SDK 建立）
- Swift 6.4 工具链
- XcodeGen（只在改动 `project.yml` 后需要）

## 目录

```
project.yml              工程定义，Xcode 工程由它生成
LimeBoard.xcodeproj      生成产物，可直接打开
Apps/iOS/Sources         iOS 与 iPadOS 应用
Apps/macOS/Sources       macOS 应用
Assets/AppIcon.xcassets  两端共用的应用图标资源
Packages/LimeBoardCore   模型、仓储、图片、导出（不依赖界面）
Packages/LimeBoardSharedUI  设计 token 与共享组件
design/limeboard        图标的源资产、Icon Composer 包与渲染结果
```

## 不开 Xcode 的运行脚本

`scripts/run.sh` 把常用命令固定下来，避免每次都开 Xcode：

```bash
scripts/run.sh mac                                  # 构建并启动 macOS 版，增量 3~5 秒
scripts/run.sh sim "iPad Pro 13-inch (M5)" -seedDemo # 装到模拟器并启动
scripts/run.sh device                               # 装到已连接的真机并启动
scripts/run.sh device iPad                          # 按名字挑设备（插了多台时用）
scripts/run.sh sim-open                             # 打开模拟器窗口
scripts/run.sh list                                 # 列出可用模拟器与真机
scripts/run.sh test                                 # 单元测试 + 界面测试
scripts/run.sh build                                # 只构建两端
```

调界面建议用 macOS 版：没有模拟器开销，构建产物在 `build/DerivedData`（已被 git 忽略）。模拟器命令会自己挑一台运行时装好的设备，Xcode 里同名的无效条目会被跳过。

`scripts/check-sync.sh` 是SYNC配置的只读检查：列出 entitlements 文件与其中列出的 CloudKit 容器、每个构建配置用的是哪份 entitlements，以及已构建产物的 entitlements 与内嵌描述文件。它不构建、不改文件，接 CloudKit 时用它确认「Debug 与 Release 切到了不同容器」。

真机运行需要在 `configs/Signing.xcconfig` 填好 `DEVELOPMENT_TEAM`，首次运行会要求设备解锁并信任这台电脑。

iPad 没有模拟器之外的替代品：iPadOS 界面只能跑在 iPad 或 iPad 模拟器上。想快速看 iPad 布局，两种办法：

- 用模拟器但不开窗口：`scripts/run.sh sim "iPad Pro 13-inch (M5)"` 大约 13 秒，需要看画面时再 `scripts/run.sh sim-open`。
- 接一台 iPad（iPadOS 27 及以上）后 `scripts/run.sh device iPad`。
- 只想看布局的话，把 macOS 窗口拖到接近 iPad 的比例（约 1024×1366 点）也能看到同样的宽屏布局，因为列宽与列数都按宽度判断。

## 构建

工程文件是生成的，改过 `project.yml` 之后重新生成：

```bash
xcodegen generate
```

构建两个平台：

```bash
xcodebuild -project LimeBoard.xcodeproj -scheme LimeBoard -destination "platform=iOS Simulator,name=iPhone 17" build
xcodebuild -project LimeBoard.xcodeproj -scheme LimeBoardMac -destination "platform=macOS" build
```

也可以直接用 Xcode 打开 `LimeBoard.xcodeproj`，选 `LimeBoard`（iOS）或 `LimeBoardMac` 运行。

## 签名

签名设置放在 `configs/Signing.xcconfig`，工程从这里读，所以改签名不要动 Xcode 的 Signing & Capabilities 面板——下次 `xcodegen generate` 会把它覆盖掉。

- **两端都接 iCloud**：两个目标都要带 iCloud 容器的描述文件，因此都需要付费账号的 Team。`scripts/run.sh` 里的 macOS 构建带 `-allowProvisioningUpdates`，让 `xcodebuild` 自己去门户生成描述文件；第一次跑需要网络，并且 Xcode 里已登录该账号。
- **模拟器**：不需要描述文件，开箱可用；但模拟器只连 CloudKit 的开发环境。
- **真机（iPhone / iPad）**：iOS 真机安装同样需要描述文件。Xcode → Settings → Accounts 添加自己的 Apple ID，复制该账号的 Team ID，填进 `configs/Signing.xcconfig` 的 `DEVELOPMENT_TEAM`，保持 `CODE_SIGN_STYLE = Automatic`。
- 免费的个人账号不提供 iCloud capability，因此免费账号只能跑不启用SYNC的改动（见技术方案 6.2）。
- 当前的 bundle id 是 `com.jiangweiku.limeboard`、`.uitests` 与 `.mac`。如果真机安装报 bundle id 被占用（`The app identifier ... is not available`），把它改成自己域名下的唯一标识再重新 `xcodegen generate`。
- 签名用自动签名（`CODE_SIGN_STYLE = Automatic`），Team 写在 `configs/Signing.xcconfig`。手动签名在没有写死描述文件时会报 `requires a provisioning profile`，所以不要切回 Manual。

## 测试

业务核心的单元测试不依赖界面：

```bash
swift test --package-path Packages/LimeBoardCore
```

在 iOS 模拟器上验证核心能否编译：

```bash
swift build --package-path Packages/LimeBoardCore --triple arm64-apple-ios27.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

## 界面测试

跨列拖拽有一条 UI 测试，跑在 iPad 模拟器上（宽屏才会同时显示多列）：

```bash
xcodebuild -project LimeBoard.xcodeproj -scheme LimeBoard \
  -destination "platform=iOS Simulator,name=iPad Pro 13-inch (M5)" test
```

另外附带一个最小验证台，用启动参数 `-dragHarness` 打开，只有两列、没有滚动容器，用来判断拖拽问题出在 API 用法还是布局。

## 演示数据

两个应用都支持两个启动参数，用于截图与冒烟测试：

- `-seedDemo`：库为空时写入一套演示数据（空间、看板、三列、带标签与清单的卡片）。
- `-seedImages`：演示数据附带背景图与卡片封面（需要 `-seedDemo`）。
- `-seedArchived`：演示数据里留一张已归档的卡片，用于验证归档列表。
- `-openFirstBoard`：启动后直接进入第一个看板。
- `-openFirstCard`：启动后直接打开第一张卡片的详情。
- `-openArchive`：启动后直接打开归档面板。
- `-openBackgroundPicker`：启动后直接打开背景选择器（iOS）。
- `-resetStore`：启动前清空本地数据（截图与测试用）。

在 Xcode 里通过 Scheme 的 Arguments 传入，或在命令行：

```bash
xcrun simctl launch booted com.limeboard.app -seedDemo -openFirstBoard
```

## 当前进度

已完成业务核心与工程骨架：数据层（八个实体、排序键、仓储、图片存储、JSON 导出）与 CloudKit SYNC的 P0/P1（配置与隔离、单设备往返）有 106 个单元测试；两端应用能启动、读写数据并渲染看板页，Debug 构建连开发容器、Release 构建连生产容器。界面目前是最小可用版本。

SYNC的后续阶段（状态机与界面刷新、图片SYNC、生产发布）见 `docs/cloudkit-sync-design.md` 第 15 节。运行 `scripts/check-sync.sh` 可以随时确认当前构建连的是哪个容器。

## 文档

- `docs/requirements.md`：功能范围、每层的行为、验收场景。
- `docs/tech-design.md`：技术路线、工程结构、数据模型与各项技术决策，每条断言都标了依据。
- `docs/cloudkit-sync-design.md`：CloudKit 多设备SYNC方案，含开发容器与生产容器的划分、数据隔离、冲突处理、媒体SYNC与发布流程。
- `docs/docs-review.md`：文档评审记录，含被推翻的结论与修订原因。
- `docs/adr/`：架构决策记录，每份说明一个决定的背景与后果。
- `GLOSSARY.md`：产品的领域语言，代码与文档里的术语以它为准。

`.ai/` 是被 git 忽略的临时目录，放截图、草稿这类不进版本库的产物。设计参考截图（Trello 的界面）属于第三方素材，没有随文档入库。
