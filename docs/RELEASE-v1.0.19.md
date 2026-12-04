# Release v1.0.19 · 恢复 iOS 原生播放器触控

## 修复内容

- 移除 v1.0.18 在播放器表面使用的 SwiftUI `simultaneousGesture(including: .all)`。
- 该父层手势覆盖 AVKit 子视图后，用户反馈原生播放/暂停、时间轴等按钮需要多次触摸才响应；本次不再把 app 手势扩展到 AVKit 控件。
- AVPlayerViewController 恢复独占其原生播放控件的触摸与手势处理。

## 保留内容

- 不增加常驻按钮。
- 贝小果工具栏保留既有播放开始时短暂显示与自动隐藏逻辑。
- 不改播放器布局、媒体取源、AVPlayerItem、Range/CENC、HLS、换集、弹幕、电视接力、进度记录和倍速同步。
- 本次不声称已完成“轻点视频画面同时显示两套控制栏”；该交互暂时搁置，优先保证原生操作可靠。

## 验证

CI 会运行已有 Core 测试、iOS 15.0 基线检查、模拟器构建、设备 Archive 和未签名 SideStore IPA 检查。静态脚本新增回归保护，禁止在 PlayerScreen 对 AVKit 子视图安装全局同步/ UIKit 点击识别器。

CI 成功仍不等于真机验收。安装后首先验证原生中心播放/暂停单击响应、时间轴拖动、AirPlay 和 PiP。
