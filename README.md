# cobo_swift

基于 [Costben/COBO](https://github.com/Costben/COBO) 的原生 Swift / SwiftUI 微博客户端，支持 iOS 17+，无需 Kotlin、Gradle 或第三方 UI 库。

**[下载最新 Release](https://github.com/nembx/cobo_swift/releases/latest)** · [查看构建状态](https://github.com/nembx/cobo_swift/actions/workflows/release.yml) · [功能与使用说明](docs/native-client.md)

## 界面预览

首页以圆角卡片展示「推荐 / 关注」，转发原文单独分区。向下浏览时，底栏收为左侧的「微博」圆钮，轻点即可原地展开；点右侧箭头直接回到顶部，不刷新时间线。要刷新，请下拉或快速双击展开后的「微博」。卡片中的 @、话题和网页链接可直接点开。

「我 → 偏好设置」可调整全应用字号，也可自定义底栏顺序和左侧快捷按钮。在底栏胶囊上横拖，蓝色选中块跟随手指，松手才切换；iOS 26 及以上使用原生液态玻璃透镜，旧系统使用系统材质。

<img src="docs/dock-drag.gif" width="360" alt="底栏实录：玻璃透镜跟随手指滑过发微博，松手后切换到我">

| 首页 · 默认底栏 | 微博正文 · 操作底栏 |
| --- | --- |
| <img src="docs/dock-light.png" width="230" alt="浅色首页，底部是主导航和发微博按钮"> | <img src="docs/post-detail.png" width="230" alt="评论和转发可切换，底部是四个正文操作"> |
| **我 · 本地模式** | **首页 · 自定义底栏** |
| <img src="docs/profile-local.png" width="230" alt="未登录的个人页，展示登录入口、本机内容及偏好设置"> | <img src="docs/dock-dark.png" width="230" alt="深色首页，左钮设为搜索，消息移到右侧"> |

截图来自 iPhone 模拟器，内容为 UI 测试数据。

## 下载与安装

- `cobo_swift-unsigned.ipa` 是 **未签名的真机安装包**；请用自己的 Apple 签名安装，或在 Xcode 打开 `CoboNative.xcodeproj`，选择 Team 后直接运行。首个历史版本 `build-1` 的附件以 `CoboNative` 命名。
- `cobo_swift.dSYM.zip` 是与该 IPA 匹配的调试符号，分析崩溃时请保留同一 Release 的版本。
- `SHA256SUMS` 包含上述两个文件的 SHA-256。将三者下载到同一目录，运行 `shasum -a 256 -c SHA256SUMS` 即可校验。

## 自动发布

每次推送到 `main`（包括合并 PR）都会运行模拟器测试并打包。测试通过后，每个应用版本只发布一次：Release 标题和标签都取自 IPA 的实际版本，例如 `v1.2.0`。同一版本再次推送或重跑时，不重复创建、不覆盖已发布的附件。IPA 内部仍保留 Apple 构建号，可在「我 → 关于」查看；历史标签和下载地址不变。

发布新版本时，修改 `project.yml` 的 `MARKETING_VERSION`，运行 `xcodegen generate --spec project.yml`，并在 `docs/releases/<版本号>.md` 写明用户可见的更新（见 [1.1.0 更新说明](docs/releases/1.1.0.md)）。CI 会把对应说明和本次推送的提交摘要写入 Release 正文；缺少该版本说明时不会发布。提交采用 Conventional Commits，例如 `fix(auth): 修复会话恢复`。

PR 只测试和打包，不发布；失败的构建不会生成公开 Release。也可以在 Actions → **Build and Release iOS** → **Run workflow** 选择 `main` 补发尚未发布的版本；要发布新的安装包，请先提升应用版本号。

本地执行 `bash scripts/package.sh` 可在 `dist/` 生成相同类型的三个文件。构建产物不提交到 Git。
