# Beixiaoguo Playback Core — 开发路线入口

> 本文件维护当前执行授权、阶段状态与权威文档入口。技术实现以 `docs/PLAYBACK-CORE-ARCHITECTURE.md` 为准，实际提交与验证证据以 `docs/HANDOFF.md`、GitHub main 和 Actions 为准。

## 当前执行授权（2026-12-05）

**产品经理已明确授权豁免 Gate A/B/C 的人工阻塞与阶段间人工确认，要求连续推进 M0–M7，并发布供 iPhone 13 Pro Max 真机统一验收的无签名 IPA。**

该授权覆盖本文件及 `docs/HANDOFF.md` 中先前“Gate A 关闭后才允许启动 M0”“M0 真机验收后才允许主 App 集成”“阶段间等待人工确认”的流程性限制。开发者应直接在 `main` 上持续推进，不中途等待人工确认。

授权不等于技术测试通过，也不允许伪造真机结果。Gate A 原始诊断数据、M0 的硬解/音画同步/PiP/热量/内存结果、iOS 15.6 与 16.1 真机验收仍须如实标记为“待验证”；自动化 CI 不能替代真实设备验收。新 Release 是供用户验收的测试候选，不能宣称已经通过设备验收。

## 当前状态

- 当前正式 App 仍由现有 AVPlayer 播放；未有证据表明自研解码链已经接管播放。
- 独立 SwiftPM product/target `BeixiaoguoPlaybackCore` 已包含 PTS 有界重排缓冲、60Hz 解码后显示帧选择、双引擎路由、基于 AVAssetReader 的本地 progressive MP4 压缩样本读取、VideoToolbox H.264/HEVC 解码封装，以及 AVSampleBufferAudioRenderer / AVSampleBufferRenderSynchronizer / AVSampleBufferDisplayLayer 共享时钟渲染适配器。2026-12-06 修正 iOS 15–16 VideoToolbox availability：旧系统传 nil decoder specification 并用 VTIsHardwareDecodeSupported 报告 codec 能力，iOS 17+ 才请求 Enable 并查询运行时属性；弹幕 12% ratio 变量也恢复以满足原有布局守卫。VideoToolbox iOS 15–16 availability 与弹幕 ratio 守卫已在后续 CI 通过；完整 12 步流水线在 Run #215（348535a）全部成功。当前 sample-table parser 与 sample-buffer 桥接分别由新 Actions 独立验证，不能把旧 Run 的成功套用于最新提交。
- 播放实验室已加入持久化“自动（MP4 自研优先策略）/仅使用 AVPlayer”偏好；旧设置缺省迁移到自动。播放器诊断可复制完整报告并显示实际路由原因。因解码/显示/音频管线尚未接入 PlayerManager，自动 MP4 仍明确回退 AVPlayer，未知的硬解/FPS/同步数值保持 UNKNOWN。
- 弹幕视图已改为消费 engine-neutral `PlaybackMediaClock`，使用显示刷新回调读取媒体时间，不再绑定 `AVSynchronizedLayer(playerItem:)`；当前 adapter 仍返回 AVPlayer 时钟，后续切换自研引擎无需重写弹幕层。
- StreamLoader 的 MP4ByteSource 精确 RAM Range/CENC 解密、progressive MP4 sample-table parser、AVC/HEVC compressed sample factory、image-backed renderer bridge 已由 Run #227（commit 889e275）完整 CI 验证。随后新增 VideoToolboxMP4PlaybackPipeline：基于 sample table 顺序读取并提交压缩 sample 到 VT，依据所有未提交/未完成 sample 的最小 PTS 计算严格安全水位；PlaybackVideoOutputPump 完成 PTS reorder、60Hz tick 选帧与 renderer backpressure retry，并将 SampleBufferDisplayLayer 注册到共享 synchronizer。VT submission permit 最大为 4，已解码图像队列独立设上限；超过显示队列上限时 fail closed，不静默丢帧。当前这是视频核心管线，不代表音频闭环、seek/rebuild、PiP 生命周期、PlayerManager 双引擎激活或真机验收已完成；这些仍需后续提交和独立 CI/设备验证。
- 不引入 libmpv 或其他重型第三方播放内核；不推倒重写主 App。
- progressive MP4 为自研核心目标；HLS、AirPlay 视频直投、异常封装/解码失败必须保留 AVPlayer 兜底。
- 渲染固定使用 AVSampleBufferDisplayLayer；音频时钟采用 AVSampleBufferAudioRenderer + AVSampleBufferRenderSynchronizer；最低 iOS 15.0。

## 权威文档

1. [完整播放核心架构](docs/PLAYBACK-CORE-ARCHITECTURE.md)：冻结技术边界、媒体时序、解码/渲染、PiP、RAM-only、验收标准。
2. [开发交接](docs/HANDOFF.md)：每轮工作状态、提交、测试、CI、未完成风险。
3. [项目总览](README.md)：主 App 功能、版本与发布记录。

## 连续执行路线（M0–M7）

- **M0**：独立验证 App/测试素材；AVAssetReader 压缩样本读取；VideoToolbox 硬解与真实硬件状态；DTS/PTS 与 B 帧重排；显示帧调度；AVSampleBuffer 音频/统一时钟；Sample Buffer PiP。
- **M1–M2**：完善 H.264/HEVC 样本、回调代次、资源有界、iOS 15/16/17 renderer availability、错误恢复和确定性测试。
- **M3–M4**：StreamLoader 的 MP4ByteSource 精确 RAM Range/CENC 解密、progressive MP4 sample-table parser、AVC/HEVC 压缩样本工厂、image-backed renderer bridge 已在 Run #227（commit 889e275）完整 CI 验证。VT→PTS reorder→60Hz display scheduler→SampleBufferRenderer pipeline 在 commit b8fbb70 首次接通，Run #228 因 Task 返回类型问题编译失败；修复提交 6a47465 经 Run #229（47597891001）全绿：50 tests、1 skipped、0 failures，SDK smoke、Simulator Release、Device Archive、无签名 IPA 校验与 artifact upload 均成功（artifact 15965797766）。commit d5baed9 增加 suffix-min PTS decode-ahead pacing 与首帧 clock priming；Run #230（47598692675）测试与 SDK smoke 已通过，Simulator Release 仍在执行。commit 69121da 的 AAC-LC 工厂在 Run #231（47598982412）编译失败，根因为 CMAudioFormatDescriptionCreate 导入参数标签错误（streamBasicDescription 应为 asbd，并且缺失 layoutSize/layout）；测试未运行，后续步骤跳过。最新修复提交将改正 API 标签，并增加可注入共享时钟的 VideoToolbox 视频 pipeline 与 MP4AACAudioPlaybackPipeline：单样本 RAM 解封装、250ms 音频排队上限和 renderer 背压重试；这些新增代码需由修复提交的 Actions 独立验证。实际 CADisplayLink 接线、长时 A/V sync、seek/generation/lifecycle、PiP、PlayerManager 双引擎与 AVPlayer fallback 仍待完成。
- **M5–M6**：已新增 PlaybackEngine / PlaybackSeekableEngine / DisplayTickPlaybackEngine 能力协议、AVPlayerEngine 和 CustomMP4Engine 协调器。PlayerManager 已以 AVPlayerEngine 包装现有 AVPlayer，但 active engine 仍为 AVPlayer、customEngineEligible 仍 false；CustomMP4Engine 已能组建共享时钟 VT 视频 + AAC 音频 pipeline，但尚未支持 seek/rebuild，也未接到 SwiftUI display surface / CADisplayLink / PiP / 生命周期和回退 UI。本提交待 CI 验证；不得把 facade 的存在表述为已完成主播放器双引擎集成。
- **M7**：测试、iOS 15 静态门禁、模拟器构建、设备 Archive、无签名 IPA、Release Notes、正式 GitHub Release。每项结果分别记录，不混为一谈。

> 启动规则文件状态：当前 main 未找到 `docs/GPT_HANDOFF_PROMPT.md` 和仓库根目录 `AGENTS.md`（GitHub 404）；不得假称已读取。每轮以现存 `docs/HANDOFF.md`、本文件、架构文档、工作流和用户当前指令为准，直到这两个文件实际加入仓库。

## 每轮启动

读取本文件、`docs/HANDOFF.md`、`docs/PLAYBACK-CORE-ARCHITECTURE.md`，检查 main、最近提交、正式 Release、Actions 运行和 jobs；从实际仓库状态继续。直接在 main 原子提交；失败时调查修复并重新触发 CI。

**当前工作状态：MP4 Range、sample-table、压缩样本构造和 VT→PTS reorder→display scheduler→SampleBufferRenderer 视频管线已有代码与确定性测试基础；继续完成音频、seek/lifecycle、PiP、PlaybackEngine 双引擎以及 PlayerManager 主路由。当前仍未形成已接管主播放器的 CustomMP4Engine，不能将视频管线称为 App 级完整播放引擎。**
