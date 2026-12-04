# Release v1.0.20 · 常驻工具栏入口与原生倍速同步

## 用户可见变化

- 时间/电量胶囊不再属于会自动隐藏的工具栏；它固定在屏幕顶部中间，作为唯一常驻的 SwiftUI 工具栏呼出按钮。
- 竖屏将胶囊放在 TrueDepth 安全区下沿；横屏同样固定在顶部中间。
- 轻点胶囊只展开贝小果工具栏；其余工具栏仍按既有规则自动隐藏。
- 不在视频画面或 AVKit 视图层级增加点击手势。

## 原生倍速同步

- iOS 16+ 的 AVKit 原生倍速菜单以 `AVPlayer.defaultRate` 表示选中速度；PlayerManager 现在观察这个值并同步到 `speed`。
- 从 SwiftUI 菜单选倍速时，反向更新 `defaultRate`，使原生菜单的选中状态也能同步。
- 恢复播放时 iOS 16+ 使用 `AVPlayer.play()` 读取已选定的 defaultRate，不再把原生速度覆盖回旧的应用状态。
- iOS 15 保留现有自定义倍速与 `playImmediately(atRate:)` 兼容路径。

## 不变的范围

没有修改 AVPlayerItem 创建与替换、媒体取源、Range/CENC、HLS、换集、弹幕、电视接力、进度记录或现有工具栏布局与自动隐藏时长。

## 验证

CI 执行 iOS 15 基线检查、Core 单元测试、真实匿名 SDK smoke test、模拟器构建、设备 Archive 和 SideStore IPA 检查。实际 native menu / defaultRate 同步仍需在支持 AVKit 原生倍速菜单的 iOS 版本上实机确认。
