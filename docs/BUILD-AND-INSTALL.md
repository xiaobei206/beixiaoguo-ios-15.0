# 构建、IPA 与 SideStore

## 当前版本：v1.0.80（Build 80 · iOS 15.0+；全量审计稳定性与诊断收口）

本版修复四个片库页面的首屏自动翻页、后台分页与播放器覆盖竞态，收口 SampleBuffer 前后台恢复和有界重建、Seek 缩略图及失败回退；同时折叠空 Range 遥测、保留历史诊断时间戳、去除重复 LIVE SNAPSHOT、刷新设置页诊断模式标签、清理旧诊断临时文件、补齐接力有效远端 endpoint 并消除 moov 字节数组重复复制。

SwiftPM 继续精确锁定 openhongguo v1.1.3。版本号为 Marketing Version 1.0.80 / Build 80，最低部署目标保持 iOS 15.0。CI 执行 iOS 15 API 门禁、Swift 单测、匿名 SDK smoke test、模拟器 Release、设备 Archive、SideStore IPA 结构与 SHA-256 校验；正式 Release、tag、资产与校验和以本版流水线的远端核验结果为准。

CI 生成的 IPA 是未签名 SideStore 包，需要通过 SideStore 使用自己的 Apple Account 重签安装。CI 通过不代表实机验收完成；需实测方案 A/B 三集连播、暂停高倍速、接力双端声音/回执、Range 连接复用及 PiP/后台/内存压力。

## v1.0.80 正式 Release 核验

- 正式 Release：https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.80；`draft=false`、`prerelease=false`，发布时间 2026-12-19。标签 `v1.0.80` 精确指向已测试提交 `44e6e87cf3e7b2549504e8503936faf9d99a9eb2`。
- GitHub Actions：[Run #50441549865](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/50441549865)；`test-and-build=success`、`publish-release=success`。iOS 15 API 门禁、Swift 单测、匿名 SDK smoke test、Simulator Release、Device Archive、IPA 打包和元数据门禁均通过。
- 从实际 IPA 的 `Info.plist` 核对：Bundle ID `com.xiaobei206.beixiaoguo`、显示名 `贝小果`、Marketing Version `1.0.80`、Build Number `80`、MinimumOSVersion `15.0`、平台 `iPhoneOS`、架构 `arm64`。IPA 为 CI 未签名包，需用 SideStore 通过个人 Apple Account 重签安装。
- IPA：[Beixiaoguo-iOS-15.0-v1.0.80.ipa](https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/download/v1.0.80/Beixiaoguo-iOS-15.0-v1.0.80.ipa)，7,595,068 bytes，SHA-256 `35a9782fdef2df9fd07944c92c4d5e7ce869b00e6fdeb208a78a2db0036f7006`；与 GitHub Release asset digest 及下载后的 CI artifact 一致。
- 七项必需资产全部存在且非空：IPA（7,595,068 bytes）、Device Archive ZIP（13,145,584）、Simulator ZIP（14,561,827）、`INSTALL.md`（9,203）、`IPA-STATUS.txt`（259）、`RELEASE-NOTES.md`（1,469）、`SHA256SUMS.txt`（554）。
- 下载 CI artifact 后独立重算 `SHA256SUMS.txt` 中六项，全部通过；清单本身 SHA-256 为 `08e64a43c41d7a08cf84045927cff7ead84f24bc6269533049ef4230333f063b`，与 Release 资产摘要一致。
- 真机安装、iOS 15.7/16.1 实际播放、方案 A/B 音画交接、PiP/后台恢复、内存压力及手机↔Android/电视互通仍**待实机验收**；CI 不等于真机验收。

## v1.0.70 正式 Release 核验

- 正式 Release：https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.70；tag `v1.0.70` 精确指向已测试提交 `c7d7cb571f19221ad82cea16fdd69536fa42ffa1`，`draft=false`、`prerelease=false`，发布时间 2026-12-17。
- GitHub Actions：[Run #49989349290](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/49989349290)；`test-and-build` 和 `publish-release` 均为 `success`。
- 从实际 IPA 的 `Info.plist` 核对：Bundle ID `com.xiaobei206.beixiaoguo`、显示名 `贝小果`、Marketing Version `1.0.70`、Build Number `70`、MinimumOSVersion `15.0`、平台 `iPhoneOS`、架构 `arm64`。CI 产物为未签名 SideStore IPA，须由 SideStore 使用个人 Apple Account 重新签名安装。
- IPA：[`Beixiaoguo-iOS-15.0-v1.0.70.ipa`](https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/download/v1.0.70/Beixiaoguo-iOS-15.0-v1.0.70.ipa)，7,446,218 bytes，SHA-256 `ff30397f1c13c5ab2607e57d44019387db037f1afb4162c3137c5f2680038db3`。此值与 GitHub Release 资产摘要、已下载 Actions artifact 中的 IPA 和 `SHA256SUMS.txt` 三方一致。
- 七项必需 Release 资产均已远端核验为已上传且非空：IPA（7,446,218 bytes）、Device Archive ZIP（12,668,535）、Simulator app ZIP（14,142,315）、`INSTALL.md`（7,231）、`IPA-STATUS.txt`（259）、`RELEASE-NOTES.md`（1,607）、`SHA256SUMS.txt`（554）。
- 已从独立下载的 CI artifact 对 SHA256SUMS 六个条目执行 `sha256sum -c`，全部通过。清单文件本身 SHA-256：`86eefea419794f86b15a6a03384d70aa8b2ce74dd3c2b764024d366dcc62756c`。
- 真机安装/SideStore 重签、方案 A/B 切集的音画交接、跨季续播、PiP、前后台恢复和内存压力仍未实机验证；CI 通过不代表真机验收通过。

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
- SDK：`xiaobei206/openhongguo` Swift Package 精确固定到 **1.1.3**。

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
3. 下载 Release 的 `Beixiaoguo-iOS-15.0-v1.0.70.ipa` 到 iPhone“文件”。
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

