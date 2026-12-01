# 贝小果 iOS v1.0.0（最低 iOS 15.0）

## 适用系统

- 最低部署版本：iOS 15.0
- 本次目标设备：iOS 15.6 与 iOS 16.1
- 同一份 arm64 设备 IPA，Bundle ID：`com.xiaobei206.beixiaoguo`
- 应用名称：贝小果

## 功能

本版本以已发布的贝小果 iOS 16.1 v1.0.0 为迁移基线，向下兼容 iOS 15：

- 推荐、排行榜、新剧、搜索与我的五个入口
- 自有 openhongguo v1.0.0 SDK 匿名访问
- 搜索建议、剧集详情、多季与分集列表
- 本地收藏、观看历史与播放进度保存/恢复
- AVPlayer progressive MP4 / HLS 播放
- progressive MP4 HTTP Range 加载和 CENC AES-CTR 解密
- 倍速、画质选择、上一集/下一集与自动连播
- 设置、系统外观、诊断信息和开源许可页面

## 构建与安装包

GitHub Actions 使用 macOS/Xcode 构建 iOS Simulator 产品和 iOS Device Archive；从真实设备 Archive 生成标准 `Payload/Beixiaoguo.app` IPA，并校验 ZIP 结构、Bundle ID、显示名称、MinimumOSVersion 必须精确为 15.0，以及 arm64 可执行文件。

**云端 IPA 为未签名设备包。** SideStore 导入时需要由用户自己的 Apple Account 重新签名；它不是由云端伪造 Apple 开发者证书签名的安装包。

## 验证范围

CI 包含：
- iOS 15.0 API 静态门禁及 Xcode 实际 Build Settings 校验
- openhongguo v1.0.0 SwiftPM 精确版本和 checksum 解析
- Swift 单元测试、CENC 各类加密布局测试
- 真实匿名 SDK discover / hotSearch smoke test
- iOS Simulator Release 构建
- iOS Device Archive 与 IPA 结构、元数据检查

CI 通过不等于已经在 iPhone 实机上完成安装、播放、后台切换或画中画验证；iOS 15.6 和 iOS 16.1 的实机验证仍应分别执行。
