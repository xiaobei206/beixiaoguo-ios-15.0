# 贝小果 iOS v1.0.22

- 最低部署版本：iOS 15.0
- Openhongguo SDK：1.0.7（SwiftPM exact pin，官方 XCFramework checksum）
- 新增 MP4 有界 RAM 分块预取、真实缓存进度与 CENC Range 偏移解密；短剧大小在单集预算内时整集缓存在内存，不主动写闪存。
- 播放实验室中资源预热与正文 RAM 预取为两个独立开关；关闭正文预取仍会解析播放地址和 MP4/CENC 结构。开启后，播放下一集前优先准备下一集首播数据，再用剩余 RAM 预算为后续集及当前集续缓存。HLS 目前只准备资源，未声称预下载 HLS 正文。
- 切集立即暂停旧画面，等待新 AVPlayerItem readyToPlay 和 AVPlayerLayer 首帧可显示后完成滑动，不再用固定动画时间猜测新集是否加载完成。
- 横向快进/后退与底部进度条使用同一套缩略图、目标时间、总时长和进度预览；拖动时隐藏中央播放/暂停按钮。
- 增加长按临时 2 倍速、下滑锁定、上滑恢复；顶部旋转按钮移至第二行最右侧，PiP 与局域网电视投屏独立。
- 弹幕 overlay 跟随 AVPlayerLayer.videoRect 的实际视频画幅，四条轨道从画面约 36% 高度处开始，避免竖屏刘海和顶部按钮区。
- Android 交互时序：控制栏 3 秒，提示 2 秒，切换上/下一集后控制栏 0.5 秒收起。

## 自动验证

GitHub Actions 必须通过 iOS 15.0 API 门禁、Core 测试、真实匿名 SDK smoke test、模拟器构建、设备 Archive 和 SideStore IPA 打包。自动构建不能代替 iOS 15.6 / 16.1 真机对首帧切换、缩略图、长按、CENC Range、低内存、PiP、AirPlay 和局域网电视投屏的验收。
