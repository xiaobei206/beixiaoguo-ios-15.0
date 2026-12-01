# 工程说明

## 参考来源与边界

- 本仓库的功能与代码迁移基线是已发布的 `xiaobei206/beixiaoguo-ios-16.1`，保留其 SwiftUI 页面、Combine 状态管理、匿名 SDK 适配、播放逻辑、CENC/Range 模块和单元测试。
- 产品能力参考 `xiaobei206/kaixinguo-android`；Android Kotlin / Compose 代码不直接复制到 iOS。
- 自有 `openhongguo` Swift Package 精确使用 Release v1.0.0，不跟随上游 main。该包的 Package.swift 声明 iOS 13 最低平台，因此兼容 iOS 15。
- CENC 与 progressive MP4 Range loader 源码来自自有现代参考仓库 `xiaobei206/beixiaoguo-ios`（该代码保留 MIT 许可和版权说明）。播放器与媒体加载模块不依赖现代项目的 UI / Observation 框架。
- UI 导航从 iOS 16 的 `NavigationStack` 降为 iOS 15 可用的 `NavigationView`；`LabeledContent` 改为普通 SwiftUI 行布局。状态管理继续使用 Combine。
- 搜索按钮的粗体字重使用 `Font.system(size:weight:)` 设置，不使用仅在 iOS 16 SDK 中可用的通用 `View.fontWeight` 修饰符；静态兼容门禁会拦截该 API 回归。
- CENC 测试覆盖 senc、子样本、saio 和切片读取；测试使用 CommonCrypto 加密作为独立 oracle。

## 播放路径

1. 通过 SDK `resolvePlayback(episodeID)` 获取播放模型和可选 ContentKey。
2. 按 SDK 文档规定将 hex 字符串解为 AES 密钥。
3. 未加密 HLS stream 由 AVPlayer 直接加载。
4. progressive MP4 由 StreamLoader 代理字节区间；加密内容在数据到达时按原文件偏移执行 CENC AES-CTR 解密。
5. 不将 DASH URL 伪装成 AVPlayer 可播放的 MP4，也不在密钥不可用时绕过服务端权限。

## iOS 15 兼容门禁

- XcodeGen App target 和 SwiftPM Core target 的最低平台均设置为 iOS 15.0。
- App 不使用 iOS 16+ 的 NavigationStack、NavigationSplitView、LabeledContent、ContentUnavailableView、presentationDetents、toolbarBackground 或 Observation 宏。
- 使用 iOS 15 已提供的 AsyncImage、refreshable、task(id:)、swipeActions、textSelection 与 Combine。
- 最终 IPA 的 `MinimumOSVersion` 必须精确等于 15.0，设备可执行文件必须包含 arm64。
- iOS 15.6 与 iOS 16.1 的实际安装、播放、后台切换和画中画仍需在相应真机/系统上验证，云端 CI 不冒充设备测试。
