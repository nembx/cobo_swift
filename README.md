# cobo_swift

基于 [Costben/COBO](https://github.com/Costben/COBO) 的原生 Swift / SwiftUI 微博客户端，支持 iOS 17+，无需 Kotlin、Gradle 或第三方 UI 库。

**[下载最新 Release](https://github.com/nembx/cobo_swift/releases/latest)** · [查看构建状态](https://github.com/nembx/cobo_swift/actions/workflows/release.yml) · [功能与使用说明](docs/native-client.md)

## 下载与安装

- `cobo_swift-unsigned.ipa` 是 **未签名的真机安装包**；请用自己的 Apple 签名安装，或在 Xcode 打开 `CoboNative.xcodeproj`，选择 Team 后直接运行。首个历史版本 `build-1` 的附件以 `CoboNative` 命名。
- `cobo_swift.dSYM.zip` 是与该 IPA 匹配的调试符号，分析崩溃时请保留同一 Release 的版本。
- `SHA256SUMS` 包含上述两个文件的 SHA-256。将三者下载到同一目录，运行 `shasum -a 256 -c SHA256SUMS` 即可校验。

## 自动发布

每次推送到 `main`（包括合并 PR）都会运行模拟器测试、构建 Release，然后将三个文件发布到独立的 `build-N` GitHub Release。`N` 是 Actions 运行编号，也是 IPA 内的构建号。无需手动创建 tag，也不用配置 PAT 或签名证书。

PR 只测试和打包，不发布；失败的构建不会生成公开 Release。也可以在 Actions → **Build and Release iOS** → **Run workflow** 选择 `main` 单独发一版。重跑同一次运行不会重复发布已经完成的 Release。

本地执行 `bash scripts/package.sh` 可在 `dist/` 生成相同类型的三个文件。构建产物不提交到 Git。
