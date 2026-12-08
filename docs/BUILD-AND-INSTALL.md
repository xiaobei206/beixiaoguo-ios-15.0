# 构建、IPA 与 SideStore

## 当前版本：v1.0.57（Build 57 · iOS 15.0+；基于 W1–W6 播放稳定性与生命周期加固）

本版合入 W1–W6 稳定性改进：当前分集优先预热、前后台与音频中断恢复、内存压力下缓存回收、Sample Buffer PiP 生命周期、后台持久化 flush、刷新率感知的播放调度、latest-wins Seek、可取消的字节缓存读取、MP4/CENC 输入边界校验、缓冲 watchdog、电视投屏取消清理，以及列表/搜索分页请求的取消和竞态保护。

SwiftPM 仍精确锁定 `openhongguo v1.0.8`。版本号升至 Marketing Version 1.0.57 / Build 57，最低部署目标保持 iOS 15.0。CI 将重新执行 iOS 15 静态兼容性门禁、Swift 单测、匿名 SDK smoke test、模拟器 Release、设备 Archive、IPA 元数据与 SHA-256 校验。

本版 IPA 仍由 CI 生成未签名 SideStore 包。CI 通过不等于实机验收通过；安装、后台/音频恢复、PiP、连续切集、Seek、倍速、HEVC 解码及弹幕可见性/同步仍需在目标 iPhone 上实测。

## v1.0.56 正式 Release 核验

- 正式 GitHub Release：https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.56（tag `v1.0.56`，`draft=false`、`prerelease=false`）；发布工作流：[Run #47943530266](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47943530266)，`test-and-build` 与 `publish-release` 均为 `success`。
- Tag `v1.0.56` 精确指向已测试提交 `1107e1130ebf14ee98e16765cb3a508c333a4649`；SDK SwiftPM 依赖在构建日志中确认为 `openhongguo @ 1.0.8`，并已从该版本 Release 获取 XCFramework。
- 从已上传 Actions artifact 解包核对 IPA 的 `Info.plist`：Bundle ID `com.xiaobei206.beixiaoguo`、显示名 `贝小果`、Marketing Version `1.0.56`、Build Number `56`、MinimumOSVersion `15.0`、arm64 可执行文件均符合预期。
- 七项正式资产均存在且非空：`Beixiaoguo-iOS-15.0-v1.0.56.ipa`（7,151,922 bytes）、`Beixiaoguo-iOS-15.0-v1.0.56.xcarchive.zip`（11,816,895）、`Beixiaoguo-iOS-Simulator-v1.0.56.app.zip`（13,340,599）、`INSTALL.md`（5,444）、`IPA-STATUS.txt`（259）、`RELEASE-NOTES.md`（1,130）、`SHA256SUMS.txt`（554）。
- IPA SHA-256：`968ddb971035fe102989e2440d462dce7f577a30dcab7fc941ab42e461169833`。从已下载的 CI artifact 重新计算后，SHA256SUMS 中六个条目全部匹配；manifest 自身 SHA-256 为 `14fe02dfac544c7403b66a6baf60786a0c9c23ec20f1a743298bb1ce5efd909a`，与 GitHub Release 资产摘要一致。
- IPA 是 CI 生成的未签名 SideStore 包；真实 iPhone 安装、SideStore 重签、HEVC 分集播放、弹幕可见/同步、暂停/倍速/Seek/连续切集的真机验收**仍未验证**。

## 固定目标

- 最低部署版本：**iOS 15.0**
- Bundle ID：`com.xiaobei206.beixiaoguo`
- 显示名称：`贝小果`
- UI 状态管理：Combine（`ObservableObject`、`@StateObject`），不使用 iOS 17 才提供的 Observation SwiftUI 环境注入。
- 底部导航：iOS 13+ 的 `TabView` + `tabItem`。
- SDK：`xiaobei206/openhongguo` Swift Package 精确固定到 **1.0.8**。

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
3. 下载 Release 的 `Beixiaoguo-iOS-15.0-v1.0.57.ipa` 到 iPhone“文件”。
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


## v1.0.50 formal Release and integrity

正式 Release：<https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.50>

- CI：<https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47724670238>（构建与发布均通过）。
- Release tag：`v1.0.50`，目标提交：`3d0c6a17294578878549b75fcc676e4731652474`。
- IPA：`Beixiaoguo-iOS-15.0-v1.0.52.ipa`，SHA-256：`4987f4ca3fbfb7b981400a53f521a71c17814eefb48468bb42573b898434df2c`。
- IPA 元数据经 CI 解包核对：Bundle ID `com.xiaobei206.beixiaoguo`、名称 `贝小果`、最低系统 `15.0`、架构 `arm64`。这是未签名 IPA，需由 SideStore 使用你的 Apple Account 重新签名。
- 设备实测仍需单独完成；CI 通过不代表真机播放、音画同步、PiP 或安装验收通过。

