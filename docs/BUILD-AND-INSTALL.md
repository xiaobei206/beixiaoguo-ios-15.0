# 构建、IPA 与 SideStore

## 当前版本：v1.0.48

本版本扩展自研 progressive MP4 音频支持：解析 HE-AAC v1（AOT 5）、HE-AAC v2（AOT 29）和隐式 SBR/PS 同步扩展，并通过 CoreAudio FormatList 协商输出 ASBD；保留完整 esds ES_Descriptor magicCookie 与 MP4 sample-table PTS/duration。v1.0.47 的首帧就绪竞态、续播 seek、AAC 起播预灌和零速 watchdog 修复继续保留。

## 固定目标

- 最低部署版本：**iOS 15.0**
- Bundle ID：`com.xiaobei206.beixiaoguo`
- 显示名称：`贝小果`
- UI 状态管理：Combine（`ObservableObject`、`@StateObject`），不使用 iOS 17 才提供的 Observation SwiftUI 环境注入。
- 底部导航：iOS 13+ 的 `TabView` + `tabItem`。
- SDK：`xiaobei206/openhongguo` Swift Package 精确固定到 **1.0.7**。

## 本地构建（macOS + Xcode）

需要 Xcode、Swift 5.9 或更新版本，以及 XcodeGen：

```sh
brew install xcodegen
swift scripts/make-app-icon.swift
xcodegen generate
chmod +x scripts/*.sh
./scripts/check-ios15.sh
xcodebuild -resolvePackageDependencies -project Beixiaoguo.xcodeproj -scheme Beixiaoguo
swift test --package-path BeixiaoguoCore
xcodebuild -project Beixiaoguo.xcodeproj -scheme Beixiaoguo \
  -destination 'generic/platform=iOS' \
  -configuration Release \
  -archivePath build/Beixiaoguo.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' archive
./scripts/package-unsigned-ipa.sh build/Beixiaoguo.xcarchive dist
```

在线匿名接口烟雾测试需设置 `OPENHONGGUO_ONLINE_TESTS=1`；CI 会在真实网络上开启它。

## IPA 签名边界

CI 没有你的 Apple Account、开发者证书或设备配对材料，因此不会伪造已签名 IPA。CI 先构建设备版 Xcode Archive，再把 Archive 内的 `Beixiaoguo.app` 放入标准 `Payload/Beixiaoguo.app` 目录，压缩成**未签名 IPA**。打包脚本实际解压并检查 ZIP、Bundle ID、显示名称、MinimumOSVersion、arm64 可执行文件及路径。

该包不是模拟器 app、源码 ZIP，也不是把 xcarchive 改名为 IPA。SideStore 负责使用你的个人 Apple Account 对导入的 IPA 重新签名并安装。

## SideStore 首次安装和导入

1. 按 SideStore 官方安装文档在 Windows 上完成首次配对/安装流程。初始设置需要电脑端工具和设备配对信息。
2. iPhone 上安装并打开 SideStore，按其当前说明启用 LocalDevVPN。安装、刷新和导入期间需按 SideStore 文档保持本地 VPN 工作。
3. 下载 Release 的 `Beixiaoguo-iOS-15.0-v1.0.48.ipa` 到 iPhone“文件”。
4. SideStore → My Apps → 左上角 “+” → 选择 IPA，确认让 SideStore 导入、签名和安装。
5. 如系统提示，按“设置 → 通用 → VPN 与设备管理”信任相应开发者。

官方文档（操作步骤及版本要求以实际发布版本为准）：

- <https://docs.sidestore.io/docs/installation/install.html>
- <https://docs.sidestore.io/docs/troubleshooting/common-issues>
- <https://docs.sidestore.io/docs/troubleshooting/error-codes>

免费 Apple Account 的开发签名存在有效期和 App ID 数量限制；SideStore 不是永久签名。Windows 首次配对和用户 Apple Account 授权不由 GitHub Actions 代办。

## 验证边界

- **CI 编译**：GitHub macOS runner 编译设备和模拟器目标。
- **自动化测试**：Swift Package 测试；开启环境变量时真实调用匿名 SDK discover 与 hotSearch。
- **IPA 检查**：真实设备 Archive 打包后逐项验证 ZIP 与 app 元数据。
- **SideStore 导入/重新签名**：必须在用户的 SideStore 安装和 Apple Account 环境执行。
- **iPhone 13 Pro Max / iOS 15.0 启动与播放**：必须实机验证，云端 runner 不能替代。

## 首发功能边界

当前播放器使用 AVPlayer 播放 SDK 返回的 progressive MP4 与 HLS；自有 CENC 模块负责 progressive MP4 的 Range 读取与 AES-CTR 解密。DASH manifest 不作为 iOS 原生播放路径。弹幕、AirPlay 转发专用本地媒体服务器、复杂的多集预缓存及 Android 完整诊断面板不属于这个首发实现；不要把这些标成已交付。
