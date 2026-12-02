# 贝小果 iOS v1.0.8

## 本次修复

- 播放器从根视图使用 SwiftUI \`fullScreenCover\` 呈现，移除 1×1 背景 UIKit 锚点弹出方式。
- AVPlayerViewController 与弹幕层显式铺满播放器画面容器；继续使用完整画面比例 \`.resizeAspect\`。
- 保留 AVKit 原生播放/暂停、时间轴、AirPlay、PiP、Now Playing，以及顶部倍速、旋转、方向/触摸双锁、局域网电视接力和更多操作。
- “我的”底部入口回到搜索之前；搜索位于最右侧。
- 点击观看历史进入相应详情页；详情页按 episode ID / 集数定位上次播放集，并提供续播到已保存时间点的入口。
- 详情页取消重复标题并重新组织海报、简介、收藏、季列表、续播与分集区。
- 关于页专属寄语按用户要求显示昵称“汜忆\`模糊\`”。
- 修复观看历史恢复错误文案与诊断日志插值。

## 版本信息

- Bundle ID：\`com.xiaobei206.beixiaoguo\`
- 最低系统：iOS 15.0
- Marketing Version：1.0.8
- Build：9
- SDK：openhongguo 1.0.0

## 验证边界

本次 Release 以 GitHub Actions 结果为准：Swift Package 测试、iOS Simulator 构建、iOS device Archive、IPA 元数据与结构检查。云端 CI 不等同于真实 iPhone 验收。iOS 15.6 与 16.1 真机的实际网络播放、横竖屏切换、安全区域、倍速恢复、AirPlay、PiP 和电视接力仍应逐项验证。


## 防回归检查

`scripts/check-ios15.sh` 除 iOS 15 API 基线外，还会阻止以下关键约定被无意回退：根视图直接观察播放器呈现状态、使用根级全屏播放器、播放器舞台顶部对齐、历史记录进入详情页并提供续播入口，以及关于页专属寄语文案。
