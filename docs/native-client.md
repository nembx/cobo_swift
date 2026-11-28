# Cobo 原生 iOS 客户端

独立的 Swift / SwiftUI 客户端，最低 iOS 17。不链接原项目的 Kotlin、Compose、COUI 或第三方依赖。`com.cobo.app.native` 可以与旧版并存，不覆盖原账号、历史与草稿。UI、网络和媒体均使用 Apple 框架，只有官方登录页使用 `WKWebView`。

## 安装和体验

1. 用 Xcode 16 或更新版本打开 `CoboNative.xcodeproj`，选 `CoboNative` scheme 和 iPhone。模拟器直接运行；真机在 Signing & Capabilities 里选自己的 Team，必要时改为自己的唯一 Bundle ID。
2. 真实数据通过微博移动网页接口获取。游客请求可能返回 HTTP 432；点错误提示中的登录按钮，或在「我 → 登录微博」打开官方页面，登录后点「完成」。应用不会要求粘贴密码或 Cookie，也不会跳过微博的验证。
3. 无账号或无网络时，进入「我 → 体验离线示例」。这是明确标注的只读样本，不会悄悄替换加载失败的真实数据，也不会发送任何微博或私信。
4. 在 [Releases](https://github.com/nembx/cobo_swift/releases) 下载 IPA，或在仓库根目录运行 `bash scripts/package.sh`，产物为 `dist/CoboNative-unsigned.ipa`。**未签名 IPA 不能直接安装**。如需重新生成工程文件，可运行 `xcodegen generate --spec project.yml`；平时构建不用安装 XcodeGen。

## 迁移范围

| 原生可用 | 当前边界 |
| --- | --- |
| 推荐、关注和好友圈，去重分页、下拉刷新、按账号保留首页首批帖子及续页游标（24 小时） | 没有原版全部自定义分组、附近流、跨启动精确滚动位置 |
| 热搜、微博及用户搜索、作者资料和微博、关注/取消关注、关注及粉丝列表 | 无独立超话社区或完整话题榜 |
| 原文、可点的网页链接、转发内容、两种评论排序、点赞、评论、转发、系统分享 | 无楼中楼和编辑历史 |
| 九宫格、看大图、缩放、视频及实况图的附带视频点播 | 不自动播放；无媒体下载、Live Photo 导出和应用内小窗 |
| 图文发布、最多九张照片、文字草稿、私信列表及文字单聊/群聊 | 不上传实况动图，不发私信附件，无推送通知 |
| 官方网页登录、按账号隔离的本地收藏/历史/草稿、系统外观及动态字体 | 单会话；不导入旧版数据，无多账号快速切换 |

微博接口不保证游客或所有账号都能调用。协议测试使用模拟响应，不会替用户执行真实的发布、点赞、关注或发送操作。发布前建议用自己的测试账号验收这些流程。

## 滚动验证

信息流使用系统 `List` 和微博 ID 作为行标识。`WeiboAPI` 在独立 actor 解析正文，`ImagePipeline` 在非主线程用 Image I/O 根据显示尺寸降采样，按解码后的像素开销限制内存缓存（48 MiB）。行离屏时取消图片任务；首页快照的读写也不在主线程。视频只在打开后创建播放器。

```sh
xcrun simctl list devices available
mkdir -p build
xcodebuild test -project CoboNative.xcodeproj -scheme CoboNative \
  -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" -parallel-testing-enabled NO \
  -resultBundlePath build/CoboNativeTests.xcresult
```

CI 的 `Build and Release iOS` 工作流运行功能回归并打包独立 IPA；共享 runner 不执行带时序阈值的性能用例，本地上述命令默认执行全部用例。

滚动用例用 `-sample-feed -measure-scroll` 启动：168 条固定样本分批加载，混合长短文、转发和 1/4/9 图卡片。正常启动不启用探针。用例快速滑动三次，在 XCTest 报告中同时保留系统滚动减速时间与 `Scroll frame intervals` 附件。附件只统计拖动/惯性滚动期间的 `CADisplayLink` 回调，包含样本数、P95 间隔和超出当时预期间隔 1.5 倍的次数。超过 10% 的迟到间隔会使冒烟测试失败；它不是屏幕实际呈现 FPS 或 GPU hitch 指标。

要核实原机掉帧，建议在同一台 iPhone、同一系统刷新率和低电量模式设置下，用旧版和原生版的 Release 构建浏览相同的图文，分别跑冷图和热图，再用 Instruments 的 Animation Hitches 比较 hitch time ratio 与长帧。固定离线样本复用本地图，不代表弱网、远程冷图或老机型表现。

**本次验收（2026-11-28）**：Xcode 27.2，iPhone 18 Pro / iOS 27.0 模拟器，12 项测试全部通过。最终 Debug 样本录得 611 个滚动回调间隔，P95 为 16.67 ms，其中 1 个超出当时期望间隔的 1.5 倍。无签名 arm64 Release IPA 已构建并通过 ZIP 完整性检查。当前网络不带 Cookie 读取推荐流返回 HTTP 432；未使用真实账号验证登录后的写操作，也未做新旧版本同机对照。
