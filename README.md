# cobo_swift

基于 [Costben/COBO](https://github.com/Costben/COBO) 的原生 Swift / SwiftUI 微博客户端，支持 iOS 17+，无需 Kotlin、Gradle 或第三方 UI 库。

**[下载最新 Release](https://github.com/nembx/cobo_swift/releases/latest)** · [查看构建状态](https://github.com/nembx/cobo_swift/actions/workflows/release.yml) · [功能与使用说明](docs/native-client.md)

## 界面预览

左侧圆钮点按回到顶部刷新，长按打开搜索或收藏；中间胶囊切换「消息 / 微博 / 我」，右侧加号写微博。在「我 → 显示 → 自定义底栏」可以更改左键功能、拖动按钮换位。iOS 26 及以上使用苹果原生液态玻璃；旧系统回退到系统材质。微博内容卡片保持不透明。

| 默认底栏 · 浅色 | 自定义底栏 · 深色 |
| --- | --- |
| <img src="docs/dock-light.png" width="245" alt="浅色首页，左右独立圆钮，中间是消息、微博和我"> | <img src="docs/dock-dark.png" width="245" alt="深色首页，左钮设为搜索，消息移到右侧"> |

截图来自 iPhone 模拟器，内容为 UI 测试数据。

## 下载与安装

- `cobo_swift-unsigned.ipa` 是 **未签名的真机安装包**；请用自己的 Apple 签名安装，或在 Xcode 打开 `CoboNative.xcodeproj`，选择 Team 后直接运行。首个历史版本 `build-1` 的附件以 `CoboNative` 命名。
- `cobo_swift.dSYM.zip` 是与该 IPA 匹配的调试符号，分析崩溃时请保留同一 Release 的版本。
- `SHA256SUMS` 包含上述两个文件的 SHA-256。将三者下载到同一目录，运行 `shasum -a 256 -c SHA256SUMS` 即可校验。

## 自动发布

每次推送到 `main`（包括合并 PR）都会运行模拟器测试、构建并发布三个附件。Release 标题和标签包含 IPA 的实际版本及构建号，例如 `cobo_swift v1.1.0 · Build 2`、`v1.1.0-build.2`。构建号取自 Actions 运行编号；安装后也可以在「我 → 关于」查看。原有 `build-1` 标签保留不变。

发布新版本时，修改 `project.yml` 的 `MARKETING_VERSION`，运行 `xcodegen generate --spec project.yml`，并在 `docs/releases/<版本号>.md` 写明用户可见的更新（见 [1.1.0 更新说明](docs/releases/1.1.0.md)）。CI 会把对应说明和本次推送的提交摘要写入 Release 正文；缺少该版本说明时不会发布。提交采用 Conventional Commits，例如 `fix(auth): 修复会话恢复`。

PR 只测试和打包，不发布；失败的构建不会生成公开 Release。也可以在 Actions → **Build and Release iOS** → **Run workflow** 选择 `main` 单独发一版。重跑同一次运行不会重复发布已经完成的 Release。

本地执行 `bash scripts/package.sh` 可在 `dist/` 生成相同类型的三个文件。构建产物不提交到 Git。
