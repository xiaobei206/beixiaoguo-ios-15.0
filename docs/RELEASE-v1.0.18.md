# Release v1.0.18 · SwiftUI / AVKit 同步唤出控制栏

## 用户可见变化

- 目标交互为：播放中轻点视频画面一次，同时显示 iOS 原生控制栏和贝小果 SwiftUI 工具栏。
- 撤销 v1.0.17 未通过用户真机验收的 UIKit 手势监听，改用播放器外层 SwiftUI `simultaneousGesture` 并行观察点击。
- 不增加常驻按钮；贝小果工具栏仍在正常播放时自动隐藏，并继续保持在原生控制区域下方。
- 不调整工具栏布局和两层控件之间的间距。

## 变更边界

- 不修改 AVPlayerItem 创建与替换、媒体取源、HLS、Range/CENC、换集、进度记录、弹幕、电视接力或倍速同步。
- 保留 AVPlayerViewController 原生播放/暂停、时间轴、AirPlay、PiP 和 Now Playing。
- 本次不包含独立的倍速失效/恢复修复。

## 验证状态

- GitHub Actions 将执行 Core 测试、真实匿名 SDK smoke test、iOS 15.0 模拟器构建、iOS Device Archive、未签名 SideStore IPA 结构与 SHA-256 检查。
- CI 成功只代表自动化构建和打包通过；SwiftUI 手势是否能在真实 AVKit 视图层级同时识别，仍需在 iOS 15.6 / 16.1 真机验收。
- 真机验收应覆盖单击双栏同时出现、3 秒自动隐藏、原生播放/暂停、时间轴拖动、AirPlay、PiP 和自定义工具栏操作。
