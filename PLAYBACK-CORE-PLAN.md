# Beixiaoguo Playback Core — 开发路线入口

> 本文件是新对话与开发者的导航入口。它只维护项目目标、当前阶段、执行顺序和权威文档链接；具体技术设计以架构文档为准，最新开发状态以交接文档为准。

## 当前状态

**架构已获用户确认并冻结；M0 尚未启动。**

- 当前正式 App 仍使用现有 AVPlayer 播放链路。
- 新核心计划以独立 Swift Package `BeixiaoguoPlaybackCore` 和独立 M0 验证 App 起步。
- 第一阶段只验证 progressive MP4；HLS 与 AirPlay 暂时继续由 AVPlayer 负责。
- 不引入 libmpv，不推倒重写主 App，不在 M0 阶段改动现有主 App 播放代码。
- M0 开始前必须先完成下方 Gate A；不能因为架构已冻结就提前写 M0 或替换主播放器。

## 权威文档

1. **[完整架构设计：docs/PLAYBACK-CORE-ARCHITECTURE.md](docs/PLAYBACK-CORE-ARCHITECTURE.md)**  
   技术方案和冻结约束的唯一详细说明，包括 VideoToolbox 硬解、DTS/PTS 与 B 帧重排、帧调度、音频时钟、Sample Buffer PiP、解封装、M0 结构和真机验收标准。

2. **[开发交接：docs/HANDOFF.md](docs/HANDOFF.md)**  
   每轮开发必须先检查的当前状态、已完成工作、未完成门槛、风险和下一步。若本入口与交接文档的阶段状态不一致，以最新交接记录为准，并核对 GitHub main 与 Actions。

3. **[项目总览与版本记录：README.md](README.md)**  
   主 App 的版本、发布和项目概况。

## 执行路线与硬门槛

### Gate A — 完成现有播放器的 iOS 15.6 诊断

- 使用正式发布的 **v1.0.41 / Build 41** 在目标 iPhone 13 Pro Max / iOS 15.6 上复现原来的 3× 卡顿场景。
- 收集 2× 及以上的 `PLAYBACK_SAMPLE path=high_rate` 连续采样，重点检查 targetRate、actualRate、observedMediaRate、timeControlStatus、waitingReason、bufferAhead 和缓冲状态。
- 结合切换倍速结果判断是否真的达到目标速率、媒体时间是否持续推进，以及是否发生等待或缓冲不足。
- **通过条件：** 真机证据已收集并完成归因记录；不能以 CI 通过、安装成功或单张诊断快照替代。
- **当前状态：待用户提供 iOS 15.6 真机诊断。Gate A 未关闭前，不启动 M0 实现。**

### Gate B — 独立 M0 原型

Gate A 关闭后，按冻结架构创建独立 Swift Package 和独立验证 App，不接入主 App。重点验证：

- AVAssetReader 读取本地解密 progressive MP4 的压缩样本，保留 DTS、PTS、duration、格式与同步样本信息。
- VideoToolbox 硬件解码确实启用；输入按解码顺序提交，输出按 PTS 重排。
- 仅在解码完成、PTS 排序之后、交给显示层 enqueue 之前丢弃过期显示帧；限制 VT in-flight、重排队列和显示队列，控制 IOSurface / 内存占用。
- 使用 AVSampleBufferRenderSynchronizer 统一音视频时钟；明确测试 timeDomain 与 spectral。
- 使用 AVSampleBufferDisplayLayer 和系统 Sample Buffer PiP，验证播放、暂停、跳转等系统命令回传。
- 在 iOS 15.6 真机上完成 1×–5×、音画同步、PiP、热量和内存验收。

具体数值、测试步骤和通过标准以架构文档为准；不能把 decoded FPS 或 enqueue FPS 冒充实际上屏 FPS。

### Gate C — 主 App 双引擎接入

只有 M0 通过目标真机验收后，才规划主 App 集成：

- 以 PlaybackEngine 抽象统一入口，保留 AVPlayerEngine 处理 HLS / AirPlay，并由 CustomMP4Engine 接管符合条件的 progressive MP4。
- 先抽离媒体时钟接口，并将弹幕从 AVPlayer 专属同步层解耦到 MediaClock。
- 分阶段通过 feature flag 灰度启用；保留 AVPlayer fallback 和回退路径。
- 不改变 SDK、登录、推荐、收藏等业务层，除非集成所必需并经过单独评审。

## 每轮新对话的启动要求

开始任何播放核心开发前，按顺序：

1. 阅读本文件，理解项目边界和 Gate 状态。
2. 阅读 [docs/HANDOFF.md](docs/HANDOFF.md)，确认最新进度和阻塞项。
3. 阅读 [docs/PLAYBACK-CORE-ARCHITECTURE.md](docs/PLAYBACK-CORE-ARCHITECTURE.md)，遵守冻结技术约束。
4. 检查 GitHub 当前 `main`、最近相关提交与 GitHub Actions 实际结果；不要仅凭旧对话摘要判断状态。
5. 只执行当前 Gate 允许的工作；每次改动保持原子化，更新交接文档并提供真实测试 / CI 证据。

**当前唯一下一步：完成 Gate A 的 iOS 15.6 真机诊断。** 在此之前只允许诊断分析和必要的文档维护，不允许开始 M0 源码、实验 App 或主 App 播放架构改造。
