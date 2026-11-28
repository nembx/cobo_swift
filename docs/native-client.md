# cobo_swift 原生 iOS 客户端

独立的 Swift / SwiftUI 客户端，最低 iOS 17。不链接原项目的 Kotlin、Compose、COUI 或第三方依赖。`com.cobo.app.native` 可以与旧版并存，不覆盖原账号、历史与草稿。UI、网络和媒体均使用 Apple 框架，只有官方登录页使用 `WKWebView`。

## 安装和体验

1. 用 Xcode 16 或更新版本打开 `CoboNative.xcodeproj`，选 `CoboNative` scheme 和 iPhone。模拟器直接运行；真机在 Signing & Capabilities 里选自己的 Team，必要时改为自己的唯一 Bundle ID。
2. 进入「我 → 登录微博」，在官方网页完成登录及安全验证。验证码通过后，只要微博已签发移动站会话，即使仍停在验证页，客户端也会核实账号并在成功后自动返回；没有自动返回时点「检查登录」。无需复制密码或 Cookie。游客请求可能返回 HTTP 432，这不表示已经登录。
3. 没有网络时只展示当前身份下已缓存的真实内容；没有缓存会显示错误或空状态。已验证的同一网页会话在临时断网时仍可查看本机资料；退出登录会清除会话，不会把账号资料混入游客列表。
4. 在 [Releases](https://github.com/nembx/cobo_swift/releases) 下载 IPA，或在仓库根目录运行 `bash scripts/package.sh`，产物为 `dist/cobo_swift-unsigned.ipa`。**未签名 IPA 不能直接安装**。如需重新生成工程文件，可运行 `xcodegen generate --spec project.yml`；平时构建不用安装 XcodeGen。

若已完成官方验证但未返回，在跳转提示（或「检查登录」的提示）下点「继续到微博移动站」。它会在当前登录窗口打开 `https://m.weibo.cn/`，不重发短信、不重新提交表单；只有微博确认账号后，客户端才会显示已登录。

「我」页将账号资料和本机内容分开。未登录时可查看本地收藏、历史和稍后再看；登录后，顶部资料卡显示账号封面、头像、昵称、UID、简介和微博返回的统计。点「微博」「关注」或「粉丝」打开对应列表。没有封面时使用渐变背景，缺少统计时显示「—」而不是 0；加载失败可点「重新加载资料」，不需要退出重登。此处只展示资料，不支持编辑。

## 迁移范围

| 原生可用 | 当前边界 |
| --- | --- |
| 推荐和关注双频道，去重分页、下拉刷新、按账号保留首页首批帖子及续页游标（24 小时） | 无好友圈入口、自定义分组、附近流或跨启动精确滚动位置 |
| 热搜、微博及用户搜索、作者资料和微博、关注/取消关注、关注及粉丝列表 | 无独立超话社区或完整话题榜 |
| 正文内切换评论／转发列表，热门及最新评论、楼中楼和定向回复；底部可转发、写评论、本地收藏及点赞；右上角可分享或加入稍后再看 | 无编辑历史；本地收藏不与微博账号的云收藏同步 |
| 九宫格、看大图、缩放、原图保存到「文件」、视频封面预览，以及视频和实况图的附带视频点播 | 不自动播放；微博未提供封面及配图时只显示播放入口；无视频下载、Live Photo 导出和应用内小窗 |
| 图文发布、最多九张照片、文字草稿、私信列表及文字单聊/群聊 | 不上传实况动图，不发私信附件，无推送通知 |
| 官方网页登录、按账号隔离的本地收藏/历史/草稿、稍后再看（搜索、已读/未读）、系统外观及动态字体 | 未移植原版独立的客户端密码／短信登录；单会话，不导入 KMP 版数据，无多账号快速切换 |

微博接口不保证游客或所有账号都能调用。协议测试使用模拟响应，不会替用户执行真实的发布、点赞、关注或发送操作。发布前建议用自己的测试账号验收这些流程。

在大图页点「保存原图到文件」，可选择目录保存当前图片。不需要相册权限，不压缩或转换图片；如果微博没有提供更大的原图地址，则保存它实际提供的图片。

视频卡片会优先展示微博提供的封面，没有专用封面时尝试显示第一张配图。升级前缓存的帖子没有保存封面地址；如果首页的视频仍只显示播放按钮，可以下拉刷新，重新获取这批帖子的媒体信息。

信息流、正文、评论和楼中楼共用 COBO 的时间格式：不足一分钟显示「刚刚」，不足一小时显示「N分钟前」，不足 24 小时显示「N小时前」。更早的内容按设备时区显示，当年用 `MM-dd`，往年用 `yyyy-MM-dd`。微博直接返回「昨天 12:30」等文字时保留原文。

### 短信登录的区别

原版 COBO 的 `SmsLoginScreen` 初始显示手机号和短信验证码。切换登录方式不发送短信：「获取验证码」单独发送，成功才开始 60 秒倒计时；「登录」单独提交手机号和收到的验证码，并显示成功或失败。原版另有密码入口和独立的网页登录入口。

当前 Swift 版只实现官方网页登录。页顶「验证码登录／短信验证登录」是选项卡，不是发送或提交按钮。「获取验证码」和「登录/注册」由微博页面处理。验证页返回和会话校验测试不覆盖真实短信的发送与提交。

可在 iPhone 模拟器用 `TEST_RUNNER_COBO_LIVE_LOGIN_PAGE=1 xcodebuild test -project CoboNative.xcodeproj -scheme CoboNative -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:CoboNativeUITests/FeedUITests/testPublicLoginMethodSwitchWithoutSendingSMS` 检查真实官方页面能否切换密码和短信表单。请按本机情况替换模拟器名称；此用例默认跳过，不填手机号、不发短信、不提交登录。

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

滚动测试由 UI 测试目标向 Debug 模拟器注入 48 条固定 HTTP 测试数据，覆盖长短文、转发和 1/4/9 图卡片。正式版不含模拟数据、测试传输层或体验入口。用例快速滑动三次，在 XCTest 中保留系统滚动减速时间与 `Scroll frame intervals` 附件；附件仅统计滚动期间的 `CADisplayLink` 回调。超出当时预期间隔 1.5 倍的次数超过 10% 会使测试失败；这不是屏幕实际呈现 FPS 或 GPU hitch 指标。

要核实原机掉帧，建议在同一台 iPhone、同一系统刷新率和低电量模式设置下，用旧版和原生版的 Release 构建浏览相同的图文，分别跑冷图和热图，再用 Instruments 的 Animation Hitches 比较 hitch time ratio 与长帧。固定离线样本复用本地图，不代表弱网、远程冷图或老机型表现。

**历史基线（build-1）**：Xcode 27.2，iPhone 18 Pro / iOS 27.0 模拟器，12 项测试全部通过。该版本录得 611 个滚动回调间隔，P95 为 16.67 ms，其中 1 个超出当时期望间隔的 1.5 倍。未使用真实账号验证写操作，也未做新旧版本同机对照。
