# v1.0.41 — 高倍速播放时序诊断版（iOS 15.0+）

## 范围

本版本只增加被动诊断，不改变默认播放、解码、缓冲、音频、Range 加载或渲染行为。

## 新增观测

- 选中 2× 及以上时启动每秒一次的独立墙钟采样；即使 AVPlayer 因缓冲进入 waiting 状态，也继续记录。
- 记录目标倍速与实际 `AVPlayer.rate`。
- 计算相邻采样点的媒体时间推进量 / 墙钟时间，给出实际播放时间倍率，帮助区分“请求了 3×”和“媒体时间真的以 3× 前进”。
- 同时记录 `timeControlStatus`、等待原因、连续缓冲余量、`isPlaybackLikelyToKeepUp`、缓冲空/满状态。
- 在系统提供 accessLog 时记录 dropped video frames、stalls 与 observed bitrate；不可用时明确写 UNKNOWN。
- 切换倍速后立即记录应用后的实际 rate 和播放状态。

## 保持不变

- 不增加诊断用 `AVPlayerItemVideoOutput`。
- iOS 15 继续使用既有临时 NV12 手势截图路径与 `playImmediately(atRate:)` 默认起播方式。
- iOS 16+ 继续使用既有 BGRA 路径。
- Range/MP4、CENC、HLS、RAM 预热与缓存策略不变。

CI 通过不代表已完成 iOS 15.6 / 16.1 真机播放验收。
