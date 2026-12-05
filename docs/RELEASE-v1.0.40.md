# v1.0.40 — 3× 卡顿诊断版（iOS 15.0+）

## 范围

这是一版用于采集证据的诊断版，不宣称已经修复卡顿。默认播放行为保持不变：

- iOS 15.x 继续使用 playImmediately(atRate:) 和 v1.0.39 的临时 NV12 手势截图输出 / 高倍速暂停邻集预览策略。
- iOS 16.0+ 继续使用 v1.0.37 常驻 BGRA 输出和原有邻集预览行为。
- 不增加任何仅供诊断的 AVPlayerItemVideoOutput。

## 新增观测

- 活跃 MP4 StreamLoader 每秒统计 Range 请求数、请求字节量、requestedOffset 近连续/前跳/回退重叠计数、有限的 offset 样本、内存 prefix 与 CDN 实际供数的字节数及 prefix 比例。
- readyToPlay 时记录视频编码 FourCC（若可识别则标注 H.264 / HEVC）、nominalFrameRate、estimatedDataRate、分辨率、音频变速算法、canPlayFastForward 与 automaticallyWaitsToMinimizeStalling。
- 可复制诊断报告增加目标/实际倍速、AVPlayer 状态与等待原因、缓冲标记、当前播放点连续缓冲余量、当前剧集缓存完整度、可获取的 accessLog 字段和最近 180 条进程内事件。
- 日志区分 path=speed_changed_while_playing 与 path=resume_new_item。accessLog 或当前集缓存进度为 nil 时明确报告不可用，而不是报告 0。

## 默认关闭的临时实验

1. iOS 15 新剧集起播方式：默认 playImmediately(atRate:) 或实验用的直接 rate 设速。只影响新剧集起播，不改变 iOS 16+ 或普通暂停/恢复路径。
2. iOS 15 音频变速算法：系统默认、spectral、varispeed。切换后立即改变当前 iOS 15 播放项目以便原地对照；iOS 16+ 不应用实验。

两个实验都仅保存在进程内，应用重启后恢复默认。起播实验选择标准 rate 时仍需在新剧集启动场景验证，不能仅据日志推断有效。

## 解释限制

Range offset 连续性只反映 AVFoundation 的字节访问模式。离散跳跃能支持访问模式发生变化的假设，但不能独自证明播放器切入了 I-frame-only 解码模式；连续读取同样不能独自证明根因一定位于解码或渲染层。

CI 必须通过 iOS 15 静态门禁、Core 单元测试、SDK smoke test、模拟器 Release 构建、设备 Archive、SideStore IPA 封装和 Artifact 上传。iOS 15.6 / 16.1 真机验收仍然必需；CI 不等于真机通过。
