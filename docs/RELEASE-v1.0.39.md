# 贝小果 iOS v1.0.39（Build 39）

## 按系统版本隔离高倍速播放优化

本版本修正 v1.0.38 对 iOS 16+ 也应用了 iOS 15 专项视频输出降载策略的问题。

- **iOS 15.x**：采用临时 NV12 帧输出，仅在识别到竖向切集手势时挂载，截图或取消手势后立即移除；高于 2× 时暂停邻集 AVAssetImageGenerator 首帧解码。
- **iOS 16.0+**：恢复 v1.0.37 的常驻 BGRA 帧输出，并保留高倍速时邻集首帧预览继续解码的旧行为。
- 不改变 0.5×–5× 倍速档位，不限制 3×/4×/5×，不改变 iOS 15 的 playImmediately(atRate:) 和 iOS 16+ 的 defaultRate 恢复路径。
- 保留单一 AVPlayer、AVPlayerLayer、跟手切集、PiP、AirPlay、弹幕和播放缓存架构。
- 诊断继续显示实际 AVPlayer.rate、累计丢帧和等待原因。

## 验证说明

GitHub Actions 应验证 Core 单元测试、iOS 15 静态兼容与回归门禁、模拟器 Release 构建、设备 Archive、SideStore IPA 结构和 SHA-256。上述自动化不等于 iOS 15.6 / 16.1 真机播放已经验收；需使用同型号 iPhone 13 Pro Max 分别完成 3×/4×/5×播放和上下划切集对照。
