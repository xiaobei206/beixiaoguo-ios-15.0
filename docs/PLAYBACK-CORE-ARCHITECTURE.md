# Beixiaoguo Playback Core — 架构设计提案

状态：**架构约束已冻结，M0–M7 连续实现已获授权；人工 Gate 只豁免开发顺序暂停，不豁免技术测试或真机验收。**

目标设备基线：iPhone 13 Pro Max / iOS 15.6 与 16.1；最低部署目标 iOS 15.0。
项目策略：独立 Swift Package 迭代核心，并在证据充分后接入主 App；在双引擎接入和真机验证前，主 App 继续使用现有 AVPlayer。

## 0. 决策摘要

| 领域 | 提案决策 | 边界 |
|---|---|---|
| 内核形态 | 自有 BeixiaoguoPlaybackCore | 不引入 libmpv，不引入第三方 C++ 播放内核 |
| 第一阶段格式 | progressive MP4 | HLS 暂时继续使用 AVPlayer |
| 视频解码 | VideoToolbox VTDecompressionSession | 优先强制硬件解码并验证实际硬件状态 |
| 上屏与 PiP | AVSampleBufferDisplayLayer | 保留系统原生 Sample Buffer PiP；它是输出层，不是解码器 |
| 播放时钟 | AVSampleBufferRenderSynchronizer | rate/timebase 由自有内核控制 |
| 音频 | AVSampleBufferAudioRenderer + AVSampleBufferRenderSynchronizer | 默认 timeDomain 保音调；M0 对照 spectral |
| MP4 解封装 | progressive ISO-BMFF sample-table Demuxer + MP4ByteSource | StreamLoader 提供解密 RAM Range；fragmented MP4 / 不支持 box 或 edit layout fail closed；不将策略描述为设备级零落盘实测 |
| 主 App 集成 | AVPlayerEngine + CustomMP4Engine 双引擎 | 先不替换 PlayerManager，不改现有 HLS/AirPlay |
| 弹幕 | 从 AVSynchronizedLayer / AVPlayerItem 解耦到 MediaClock | 不让弹幕知道底层引擎类型 |

不以“代码已经能播放”为完成标准。Gate A/B/C 的人工审批不再阻塞连续开发或主 App 集成；自动化测试、静态门禁与构建仍须通过。iPhone 13 Pro Max / iOS 15.6、16.1 的真实设备测试仍是最终验收必做项，未经测试不得宣称设备验收或把 UNKNOWN 诊断写成实测值；设备验收未完成时可以继续集成，但交付状态必须明确标记。

## 0.1 · 当前接入后的运行期状态机约束（2026-12-07）

主 App 当前已采用 AVPlayerEngine + CustomMP4Engine 双引擎。下列约束适用于 iOS 15.0+，是当前实现与后续修改的要求：

1. **用户播放意图属于 Engine，不属于 AVPlayer。** Pause/Resume/Toggle 必须根据 activeEngine 路由。自研引擎状态不得由 AVPlayer.currentItem、AVPlayer.rate 或 AVPlayer.isPlaying 推断。
2. **Resume 与 setRate 是两种不同命令。** setRate 在 userPaused=true 时只更新 requestedRate；只有显式 Resume 可以清除 userPaused 并恢复 synchronizer。即使 clockStarted 已为 true，只要同步器仍为 0 速且首帧/AAC priming 条件满足，也必须走底层 resume。恢复应保留当前媒体时间和有效队列，不重提已 enqueue 的 sample buffer。
3. **Watchdog 分阶段。** Startup 只确认 Manager 回传 firstFrameCommitted 与音频 priming；sample enqueue 本身不足以结束启动阶段；首帧/音频门槛满足后转 Playback Stall。用户 Pause、Seek、Range 数据读取等待与 EOF 必须独立挂起；Resume/Seek/缓冲重新开始后设短宽限期。运行期媒体时钟持续无推进仍要触发 stall recovery，且用控制代数取消旧 Pause/Resume 状态的迟到检测。
4. **firstFrameCommitted 不是物理扫描回调。** iOS 15/16 的组合判定是当前 session 首个有效视频 sample 已 enqueue、displayLayer 为 rendering、error=nil、view 已附着 window、bounds 有效、对应 CATransaction 完成。CATransaction 只表示布局/图层提交边界；CADisplayLink 只用于辅助重评估，不代表逐帧呈现通知。
5. **Overlay Gate 独立于 AVPlayerLayer。** Gate 条件包括 showDanmaku、firstFrameCommitted、window/bounds/layout、loading、episode transition、sessionID、episodeID、generation。loading=true 不清除已提交帧；普通 Pause 不重新锁首帧；切集清除旧身份并重新评估；旧回调必须被拒绝。不得因固定超时无条件放行。
6. **弹幕时间源必须是当前 activeEngine 的 PlaybackMediaClock。** DanmakuClock 与 PlaybackClock 的 ObjectIdentifier 必须相同；最终诊断快照实时读取 clockTime/clockRate，历史生命周期日志不得冒充当前时钟状态。

## 1. 为什么选这条路线

现有贝小果已经拥有 SDK、CENC 解密、MP4 Range 资源加载、RAM 缓存和自定义 UI；当前真正交给 AVPlayer 的部分包括解码时序、播放时钟、缓冲调度和画面呈现。

新内核的边界是接管 MP4 的媒体时间轴、解码提交、解码输出调度、音频呈现和视频呈现，不重写 SDK、身份系统、业务页面或现有 HLS 路径。

AVSampleBufferDisplayLayer 可以与 AVPictureInPictureController.ContentSource 配合使用；这个 ContentSource 和 AVPictureInPictureSampleBufferPlaybackDelegate 从 iOS 15 开始提供。Sample Buffer PiP 不会自动管理 AVPlayer 状态，播放/暂停、可播放时间范围、跳转和 PiP UI 状态必须由内核实现。参见 Apple Developer Documentation 的 ContentSource、PlaybackDelegate 与 WWDC21 What's new in AVKit。

AVSampleBufferDisplayLayer 仍作为 PiP 和显示层的固定载体。iOS 17 起苹果弃用了它的部分旧式 enqueue / readiness API，并提供 sampleBufferRenderer。实现时必须封装 RendererAdapter：iOS 15/16 走兼容路径，较新系统在可用时走新接口；不能为了新 API 放弃 iOS 15.0。

## 2. 视频路径与帧调度

    MP4 文件 / 解密后的字节源
        ↓
    MP4Demuxer
        ↓  压缩 Access Unit，保持 DTS / 文件解码顺序
    VTDecompressionSession
        ↓  CVPixelBuffer + 输出 PTS
    PTS 重排队列
        ↓
    Display Scheduler（读取共享 MediaClock）
        ↓  只允许在解码之后丢弃过期显示帧
    CMSampleBuffer（已解码图像）
        ↓
    AVSampleBufferDisplayLayer
        ↓
    系统屏幕 / 系统 PiP

### 2.1 关键原则

1. **解码输入按 DTS / 文件解码顺序提交，不得按 PTS 对压缩包排序。** B 帧的解码顺序与显示顺序不同，VideoToolbox 需要完整的参考帧依赖链。
2. 默认把每一个压缩 Access Unit 都交给 VideoToolbox。M0 不尝试在解码前跳过任何 B 帧；以后只有在解析出编码标准明确标记为 non-reference、且有专项测试时，才讨论跳过明确无参考依赖的帧。
3. VideoToolbox 输出回调不保证按显示顺序到达；Apple 文档对此有明确说明。每个解码完成帧必须携带输出 PTS / duration 进入独立的 **PTS 重排缓冲（B-frame reorder queue）**，先按 PTS 递增恢复显示顺序，再交给显示时钟调度器。初始容量预算可从约 4–8 帧开始，但这只是工程起点，不是固定上限；实际安全水位必须结合 codec reorder depth / SPS、GOP、VideoToolbox 正在解码的最小/最大输出 PTS 与压力测试动态确定。不能在尚未证明队列覆盖最大重排深度前淘汰帧。
4. 只在解码完成后的显示调度层丢弃过期帧。30fps 素材在 60Hz 屏幕上，即使 3× 需要 90 个源帧/墙钟秒，屏幕也最多显示约 60 个不同帧；5× 对应 150 个源帧/秒的解码工作，显示端仍按屏幕刷新率选帧。显示端少于源帧数是正常取舍，不能以牺牲参考帧解码正确性换取。
5. 使用 CMTime / 原始 timescale 表达时间戳；禁止在 demux、seek 和同步核心路径中先转换为 Double 秒再累计，以免长时间播放及变速时引入舍入漂移。

### 2.2 当前 progressive MP4 解封装实现

早期 M0 方案曾以 AVAssetReaderTrackOutput（outputSettings = nil）作为压缩样本读取原型。主线实现现已转为 MP4ByteSource + progressive ISO-BMFF sample-table Demuxer：StreamLoader 提供精确 RAM Range/CENC 解密数据，parser 建立 sample index 并保留 DTS、PTS、duration、sync 标记和 edit-list 映射，随后按样本偏移读取压缩 access unit。AVAssetReader 原型保留作历史验证/兼容参考，不再描述为当前 CustomMP4Engine 主路径。

当前 parser 支持 stts/ctts/stss/stsz/stsc/stco/co64 与受限安全子集的 elst，校验样本必须落在 mdat payload 中；fragmented MP4、未知 codec、越界样本和不支持的 edit list fail closed。上述 Range、parser、B-frame 时间戳及 seek-index 基础测试已在 Run #227（commit 889e275）通过 CI。

### 2.3 DTS / PTS 与 B 帧

MP4 的基础 sample table 处理要求如下：

- mdhd.timescale：所有 track 时间转换的原始时基。
- stts：每个 sample 的 decode duration，累加得到 DTS。
- ctts：composition offset；version 0 为无符号偏移，version 1 为有符号偏移。PTS = DTS + composition offset。
- stss：同步样本索引；若存在则用它定位 seek 随机访问点。不存在 stss 时按 ISO-BMFF 语义处理为所有 sample 均为同步样本，但必须用测试文件验证。
- stsc + stsz / stz2 + stco / co64：sample 到 chunk、sample size 与文件偏移的映射。
- elst：媒体时间与影片呈现时间的 edit list 映射，处理空 edit 和 mediaTime 起点。
- fragmented MP4 如纳入后续支持，再解析 moof / traf / tfhd / tfdt / trun；trun 的 composition offset 需要按版本解释正负值。

主线已实现上述 sample-table 子集，不再把 parser 视为 M1 的未来工作。测试清单覆盖 stts/ctts/stss/stsz/stsc/stco/co64/elst、mdat 范围、B-frame 时间戳、seek sync-sample 回溯及 unsupported/fail-closed 情况；标准未覆盖的 box/layout 仍拒绝，不宣称完整 ISO-BMFF 兼容。

VideoToolbox 输入保留 Sample 的 PTS、DTS、duration、format description 和同步/依赖附件；当前 pipeline 按 DTS/decode order 提交，异步输出先插入有界 PTS reorder queue。安全 watermark 由所有未提交样本的最小 PTS 与 VT in-flight 样本的最小 PTS 共同决定，只有严格早于该 watermark 的帧才能释放。新加入的 decode-ahead window 以 sample-table suffix-minimum PTS 限制预解码领先量，避免队列无限堆积；队列容量不足以覆盖文件声明的重排跨度时 fail closed。仍需用真实 H.264/HEVC B-frame 文件及目标设备验证最大重排、首帧、长期播放和背压行为。

### 2.4 Seek 与关键帧回溯

Seek 目标是 presentation time，不是 DTS，也不是文件 byte offset。

处理流程：

1. 将用户目标时间映射到 track media time，按 CMTime 精度定位目标 PTS 所属 sample。
2. 找出目标 sample 在 decode order 中的位置。
3. 向前回溯到最近一个合法随机访问点：普通闭合 GOP 优先使用 IDR / sync sample；HEVC CRA 或带 recovery/roll 信息的样本必须处理其 recovery semantics，不能把任意标记为 sync 的样本都假定为立即可显示的 IDR。
4. 从该随机访问点开始，按 DTS / sample decode order 提交所有必要参考样本。
5. VideoToolbox 输出仍按 PTS 重排；所有 PTS 早于 seek 目标的图像只用于重建参考/重排状态，不上屏。
6. 第一个 PTS 达到目标的输出帧作为新画面的起点。旧 decoder generation 的迟到回调必须丢弃。
7. Seek 前先暂停共享时钟、清空 display/audio 队列、刷新或重建 decoder 状态，再从新目标建立 preroll；只有音视频都达到启动门槛后才按选定倍速恢复。

M0 先在含 B 帧的真实 MP4 上验证 Reader 的 seek 起点是否确实包含前置同步样本。如果 Reader 的压缩输出不能可靠完成这件事，M0 的 fallback 是用小型 sample index 读取层解析 stss / sample offsets，再提供精确 byte/sample 起点；不得通过“从目标秒直接开始解码”绕开参考帧依赖。

## 3. VideoToolbox 与上屏策略

- 创建 VTDecompressionSession 时不强制硬解：iOS 17+ 可机会式请求硬件解码并在公开 API 可用时读取 session 实际状态；iOS 15–16 使用系统默认配置并将运行时硬件状态记为 UNKNOWN。
- M0 首先覆盖实际样本中的 H.264 8-bit 与 HEVC 8-bit SDR；HDR、10-bit、旋转元数据、色彩空间、宽色域与异常 sample description 另立测试矩阵，不在第一轮隐式承诺。
- VT 输出优先使用设备适合的 bi-planar YUV PixelBuffer；保留并正确传播色彩附件，不要无理由先转 BGRA。
- 将 VT 输出 CVPixelBuffer 封装为带正确 PTS / duration 的 CMSampleBuffer，再交给 AVSampleBufferDisplayLayer。不得把压缩 sample 再送给 Layer 让它二次解码，否则无法验证自有 VT 解码路径。
- Display Scheduler 只管理已经解码的帧。若某帧 PTS 已落后于当前媒体时钟且错过显示窗口，可以跳过其 enqueue；不得因此删掉前面的压缩参考帧。
- 所有队列有明确上限：压缩样本队列、VT in-flight frames、已解码 PTS 重排队列和 display queue 都必须有 back-pressure 与 drop policy，避免 5× 时无界增长。
- 高倍速下多余画面只能在“解码完成 + PTS 重排完成”之后、调用 AVSampleBufferDisplayLayer enqueue 之前丢弃；不得把每个已解码帧都先 enqueue 再指望 Layer 自己消化。目标是让 Layer / IOSurface 持有量有界，60Hz 屏幕不积压 90–150 个源帧/秒对应的未消费图像。丢帧决策按当前 synchronizer clock、PTS 与显示 deadline 做，不得破坏参考帧链。

### 3.1 显示帧率的测量边界

必须分别报告：

- compressed samples submitted to VT / second；
- decoded output frames / second；
- selected frames submitted to display / second；
- decoder backlog、render queue depth、过期帧数；
- renderer 提供系统性能指标时的 dropped frames / accumulated display delay。

AVSampleBufferVideoRenderer 在较新系统提供 loadVideoPerformanceMetrics，可得到系统丢帧与累计显示延迟；iOS 15.6 的 AVSampleBufferDisplayLayer 旧接口没有同等完整的公开 per-frame presented callback/指标。M0 在 iOS 15.6 必须把应用内 decode/enqueue 统计与实机上屏验证分开报告：可以用外部高帧率摄像记录显示节奏，不能把 decoded FPS 或 enqueue FPS 写成实际显示 FPS。

## 4. 音频与统一播放时钟

### 4.1 最终主选型

**AVSampleBufferAudioRenderer + AVSampleBufferRenderSynchronizer。**

理由：

- AudioRenderer 可接收压缩或未压缩音频 Sample。
- 将 AudioRenderer 加入 RenderSynchronizer 后，Synchronizer 默认使用音频 Renderer 的 clock 作为 timebase。
- 视频 DisplayLayer 的 controlTimebase 指向同一 synchronizer.timebase，音频和视频因此共享媒体时间基准。
- 变速只由同步器 rate/timebase 控制；不再各自维护一份视频时钟和 AudioEngine 时钟。

M0 的音频算法明确设置为 AVAudioTimePitchAlgorithm.timeDomain，不能依赖系统默认值。苹果将 timeDomain 定位为适合语音的中等计算量算法，支持 1/32 到 32 的 rate；spectral 是更高音质、也更耗计算量的算法，同样覆盖 1/32 到 32。varispeed 会随 rate 改变音高，不作为默认保音调方案。

### 4.2 M0 音频试验

- 主路径：压缩音频 Sample → AVSampleBufferAudioRenderer → shared RenderSynchronizer。
- **iOS 15.6 真机硬闸门：**必须分别实测 synchronizer.rate = 3.0 / 4.0 / 5.0；验证 timeDomain 与 spectral 两种算法下均无静音、明显爆音、持续漂移或不可恢复的音频 flush。不能以 API 接受 rate 值或模拟器播放作为通过依据。
- 以对白短剧为目标先测 timeDomain；同一设备、同一文件、相同速率下再测 spectral，比较音质、CPU、延迟与热量。
- 0.5× / 1× / 2× / 3× / 4× / 5×均要验证音高稳定、无持续爆音、无长时间静音。
- 设置 audioTimePitchAlgorithm 必须在时钟启动前完成。Apple 文档提示，timebase 非零时修改该属性可能让 rate 短暂变成 0；不允许把算法在播放中反复切换当成正式控制方案。
- 监听 AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification。速率变化可能令音频队列被自动 flush；收到后从 synchronizer 当前媒体时间重建足够的音频 preroll，再继续播放。
- Seek / pause / rate change 必须在同一串行化播放队列协调：暂停时钟、flush 对应队列、重新排队、校验 PTS 连续，再恢复时钟。
- AVAudioEngine + AVAudioUnitTimePitch 保留为备用研究路线。只有当 SampleBufferAudioRenderer 在 iOS 15.6 实机不能满足 0.5×–5×音质、静音/蓝牙路由或延迟要求时，才单独评审它；不能未经验证引入第二套主时钟。

## 5. Sample Buffer 原生 PiP

- MP4 Custom Engine 使用 AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:)。
- 实现 AVPictureInPictureSampleBufferPlaybackDelegate：setPlaying、timeRangeForPlayback、isPlaybackPaused、skipByInterval、didTransitionToRenderSize，以及适当的后台音频播放策略。
- PiP 的 Play 命令恢复当前用户选定 rate，不得强制回到 1×；Pause 只把共享 synchronizer rate 设为 0，不丢失 baseSpeed。
- Skip 命令调用统一 seek coordinator；完成回调必须在 seek 处理后返回。
- M0 验收 PiP 启动/退出、系统播放暂停、前后跳转、回到 App、进入后台持续播放和音频会话恢复。不能只以 PiP 窗口出现作为通过。
- **iOS 15.6 PiP 硬闸门：**Sample Buffer PiP 在 3× / 4× / 5× 下都要验证系统 PiP 窗口启动、系统播放/暂停命令回传、skipByInterval 回调触发统一 Seek、返回 App 后时钟与音轨恢复正确。
- HLS / AirPlay 仍使用 AVPlayer 自己的 PiP / 路由能力，不把 Sample Buffer PiP 强行复用到 AVPlayer backend。

## 6. 主 App 双引擎与弹幕解耦

### 6.1 PlaybackEngine

主 App 后续抽出统一 PlaybackEngine 协议，至少包括：

- currentTime / duration / selectedRate / actualRate / isPlaying / buffering state；
- play / pause / seek / selectRate；
- engine event stream、error 与 diagnostic snapshot；
- video surface / PiP ownership；
- MediaClock 接口（当前媒体时间、速率、暂停、seek generation 和时间观察）。

实现：

- AVPlayerEngine：包装目前 PlayerManager / AVPlayer，负责 HLS、AirPlay 以及暂不支持的 MP4；
- CustomMP4Engine：包装 BeixiaoguoPlaybackCore，负责本地 progressive MP4。

路由规则：

1. HLS → AVPlayerEngine。
2. AirPlay 外部播放已选中或切换到 AirPlay → AVPlayerEngine；若原本 CustomMP4Engine 正在播放，先记住媒体时间，再切换引擎并恢复到同一位置。
3. 本地 progressive MP4 → 在 PlaybackEngine 双引擎与回退路径实现后，可由显式 feature flag 选择 CustomMP4Engine；自动默认启用仍须等待自动化回归与目标真机验收。
4. Codec / sample description / CENC / seek / decoder 初始化不受支持或自研引擎失败 → 回退 AVPlayerEngine，并保留原媒体位置与诊断原因。
5. 用户界面只依赖 PlaybackEngine，不直接访问 AVPlayerItem、VTDecompressionSession 或 SampleBuffer Renderer。

### 6.2 弹幕

已检查现有 PlayerScreen：DanmakuDrawingView 通过 AVSynchronizedLayer(playerItem:) 绑定当前 AVPlayerItem。这是必须拆开的耦合点。

改造原则：

- 弹幕数据、时间偏移和轨道排布不依赖 AVPlayer。
- 弹幕动画订阅 MediaClock，不再自行查询 AVPlayer.currentTime，也不要求每个引擎都伪造 AVPlayerItem。
- seek / 切集 generation 变化时重建弹幕游标；pause、rate change 与播放恢复沿用同一媒体时间。
- MediaClock 抽象与弹幕引擎解耦已在主 App 基础代码中落地；当前 PlayerManager 仍返回 AVPlayerMediaClock。后续 CustomMP4Engine 接入时必须切换到 synchronizer-backed clock，并验证弹幕时间一致。

## 6.3 已落地的 RAM 字节源与 progressive MP4 Demuxer

当前主线已由 StreamLoader 实现 MP4ByteSource 精确范围读取，并复用既有 Range/CENC 解密路径向 parser 返回 RAM bytes。集成测试覆盖非零偏移、精确 byteCount、64 KiB 前缀复用、拒绝伪装成 Range 的 HTTP 200 全文件响应，以及软失败重试。

progressive ISO-BMFF Demuxer 已实现受支持的 sample-table 子集和 mdat payload 范围校验，并通过测试验证 B-frame PTS/DTS、sync-sample seek 回溯与受限 edit-list 映射。fragmented MP4 和不支持布局 fail closed。代码策略是不主动把媒体正文写入磁盘；但当前 CI 没有设备文件系统 instrumentation，设备级实际写入观测仍必须标为 UNKNOWN，不能仅凭 RAM API 宣称完成零落盘设备验收。

这些模块由 Run #227（commit 889e275）验证通过。后续工作集中在完整 VT 视频循环的设备验证、AAC 音频样本工厂/解封装与统一时钟、seek/generation 恢复、PiP 及主 App 双引擎集成，而不是重新规划 Range/parser。

## 7. M0 最小验证原型

### 7.1 目标

独立运行，不修改或链接主 App 的 PlayerManager，不改现有正式播放路径。

输入一份从真实短剧获取、已解密的本地 MP4 文件，跑通：

MP4 demux → VideoToolbox decode（按系统版本机会式请求硬解，不保证硬件状态可查询）→ PTS reorder / display scheduler → AVSampleBufferDisplayLayer → Sample Buffer PiP；同时接入 AVSampleBufferAudioRenderer、统一时钟、音画同步和诊断面板。

M0 测的是引擎可行性，不是全量业务播放器；不接 SDK 登录、推荐、收藏、弹幕、AirPlay 或主 App UI。

### 7.2 目录结构

    PlaybackCore/
      Package.swift
      Sources/BeixiaoguoPlaybackCore/
        Engine/
          PlaybackEngine.swift
          PlaybackClock.swift
        Demux/
          MP4Demuxer.swift
          AVAssetReaderMP4Demuxer.swift
          SampleTiming.swift
          SeekPlan.swift
        Decode/
          VideoToolboxDecoder.swift
          FormatDescription.swift
          DecodedFrame.swift
        Schedule/
          PTSReorderQueue.swift
          DisplayScheduler.swift
          PlaybackRateController.swift
        Audio/
          SampleBufferAudioOutput.swift
          AudioPitchProfile.swift
        Render/
          SampleBufferVideoOutput.swift
          RendererAdapter.swift
        PiP/
          SampleBufferPiPController.swift
        Diagnostics/
          PlaybackMetrics.swift
      Tests/BeixiaoguoPlaybackCoreTests/
        TimingTests.swift
        DTSAndPTSTests.swift
        SeekToSyncSampleTests.swift
        ReorderQueueTests.swift
        RateControllerTests.swift
      experiments/PlaybackCoreM0/
        project.yml
        README.md
        Sources/
          PlaybackCoreM0App.swift
          M0PlayerView.swift
          M0PlaybackCoordinator.swift
          LocalMediaPicker.swift
          M0DiagnosticsView.swift
        Fixtures/
          README.md
      scripts/
        check-playback-core-m0.sh

真实 MP4 不提交到 Git。M0 App 从“文件”导入后复制到自身沙盒，并显示文件 hash、codec、分辨率、fps、音频格式和 B-frame / sync sample 信息。测试文件只用于本地验收，不放进 Release 资产。

### 7.3 M0 执行顺序

- M0-a：用当前 MP4ByteSource + sample-table Demuxer 读取 progressive MP4，验证压缩 H.264 / HEVC sample、PTS、DTS、duration、format description、sync 标记及 fail-closed 行为。
- M0-b：创建 VTDecompressionSession，保留 DTS 顺序输入和异步 PTS 重排；若操作系统提供公开 session runtime hardware state 查询则记录实际值，否则明确记录 UNKNOWN。VTIsHardwareDecodeSupported 只能报告 codec 能力，不等价于某个 session 的硬解证明。
- M0-c：将解码 PixelBuffer 封装成 image SampleBuffer，接入 AVSampleBufferDisplayLayer、共享 synchronizer 和 60Hz display tick；在首帧 enqueue 前保持时钟暂停。
- M0-d：接入 AAC sample factory / AVSampleBufferAudioRenderer、timeDomain / spectral A-B 测试，完成统一 rate、pause、seek、audio flush / repreroll 和实测 A/V offset。
- M0-e：加入 Sample Buffer PiP Delegate，验证系统控制、前后台及音频中断恢复。
- M0-f：报告 decode/enqueue/drop/queue 等应用层统计，并通过外部设备观测或可用系统 API 验证真实显示节奏；不得把 enqueue FPS 冒充 presented FPS。

每个子阶段先有本地单测与模拟器构建；但 M0 最终 Go / No-Go 只由 iOS 15.6 真机决定。

## 8. M0 真机验收标准

目标设备：用户确认的 iPhone 13 Pro Max / iOS 15.6 (19G71)。最低部署仍是 iOS 15.0；M0 通过后再加 iOS 16.1 回归。

测试素材：至少一份真实 HEVC 1080p30、含 B 帧和音轨的已解密短剧 MP4；另准备 H.264 对照文件。素材需包含可测量音画同步的周期性声画标记或等效同步测试片段。

每档 0.5×、1×、2×、3×、4×、5×连续播放至少 90 秒；5×另做 5 分钟持续压力测试。

必须全部满足：

1. 对系统公开提供 session runtime hardware-status 查询的版本，记录并要求实际 session 状态为 true；对 iOS 15/16 等无可用公开运行时查询的版本，明确标记 UNKNOWN。codec-level VTIsHardwareDecodeSupported 不能替代 session 状态证据，也不能将 UNKNOWN 写成 true。硬解运行状态与播放体验/吞吐结果分开验收。
2. 目标速率与 synchronizer 实际 timebase rate 一致；启动后稳定播放时，媒体时钟推进与目标倍速误差不超过 2%。
3. 30fps 源素材在 5×时需要持续解码约 150 个源帧/墙钟秒；显示层按设备 60Hz/120Hz 刷新上限挑帧。解码队列不能持续增长，不能通过解码前丢参考帧伪造“播放流畅”。
4. 没有绿屏、花屏、长时间静止画面、非预期黑帧或 decoder corruption。显示节奏以实机测量为准；iOS 15.6 不把 decode FPS 冒充 actual display FPS。
5. 音画同步误差目标不超过 80ms；切速、seek、暂停恢复后不得持续漂移或明显爆音/静音。
6. Sample Buffer 原生 PiP 能正常启动、退出、暂停/恢复、前后跳转；进入后台至少持续验证 60 秒。
7. 5× 5 分钟压力测试不出现持续 thermalState serious 或 critical；报告 Instruments CPU / Energy、内存峰值、VT in-flight 峰值、PTS 重排队列深度、AVSampleBufferDisplayLayer enqueue 帧数和 display queue 深度。解码后的非显示帧必须在 Layer enqueue 前丢弃；Layer / IOSurface 队列必须有硬上限，不能随播放时间增长。
8. 至少完成三轮冷启动测试及一次连续切换速率测试。每轮都保存机器可读诊断报告，包含文件 hash、设备/系统、编解码信息、硬件解码状态、目标/实际 rate、decoded/submitted FPS、掉帧/延迟、A/V drift、thermal 和内存。

若 5×硬件解码吞吐无法持续达到输入帧率×5，或音频/画面/热量任一项失败，M0 不得接入主 App。先定位瓶颈，再决定是否调整目标能力或重做设计；不能用放宽指标掩盖失败。

## 9. 实施状态与设备验收约束

### Gate A — 既有 AVPlayer 诊断

Build 41 已增加独立墙钟 PLAYBACK_SAMPLE 采样代码，v1.0.41 / Build 41 已于 2026-12-05 发布。iOS 15.6 真机 3×诊断仍需在目标设备完成，CI 成功不等于真机诊断收口；但缺少该人工诊断不再暂停 M0–M7 的代码开发或集成。现有 AVPlayer 默认播放策略不因此改变。

### Gate B — 连续实现，不再等待人工审批

用户已确认架构方向并豁免 Gate A/B/C 的人工审批暂停，允许连续推进 M0–M7。该豁免不降低自动化测试、iOS 15 静态门禁、编译、资源上限、错误回退和真实设备验收标准。代码可直接持续实施、提交和集成；每个模块必须分别标记为已实现、已集成、CI 已验证或真机已验收，不能混为一谈。

### Gate C — 默认启用与交付验收

Gate C 的人工审批不再作为开始代码集成的前置条件；PlaybackEngine 抽象、MediaClock/Danmaku 解耦、CustomMP4Engine 和回退逻辑可连续推进。正式默认启用/交付仍须满足自动化回归，并完成 iPhone 13 Pro Max iOS 15.6 与 16.1 目标设备验收。未完成真机验证前，AVPlayer 继续作为安全默认引擎；不能宣称真机验收或发布完整自研引擎。

## 10. 参考资料

- AVAssetReaderTrackOutput outputSettings（nil returns samples in decode order）： https://developer.apple.com/documentation/avfoundation/avassetreadertrackoutput/outputsettings
- VTDecompressionOutputCallback（callbacks are not necessarily called in display order）： https://developer.apple.com/documentation/videotoolbox/vtdecompressionoutputcallback
- AVAssetResourceLoader（custom resource loading for AVURLAsset; AVAssetReader compatibility must be tested）： https://developer.apple.com/documentation/avfoundation/avassetresourceloader
- VTDecompressionOutputCallback： https://developer.apple.com/documentation/videotoolbox/vtdecompressionoutputcallback
- AVSampleBufferDisplayLayer： https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer
- AVSampleBufferRenderSynchronizer： https://developer.apple.com/documentation/avfoundation/avsamplebufferrendersynchronizer
- AVSampleBufferAudioRenderer： https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer
- Time Pitch Algorithm Settings： https://developer.apple.com/documentation/avfoundation/time-pitch-algorithm-settings
- AVPictureInPictureController.ContentSource： https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class
- AVPictureInPictureSampleBufferPlaybackDelegate： https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate
- AVSampleBufferVideoRenderer / AVVideoPerformanceMetrics： https://developer.apple.com/documentation/avfoundation/avsamplebuffervideorenderer
- WWDC21 What's new in AVKit： https://developer.apple.com/videos/play/wwdc2021/10290/


### AAC CI 验证状态（2026-12-06）

AAC-LC ESDS/AudioSpecificConfig factory 的首次 CI（Run #231 / commit 69121da）在 SwiftPM compile 失败，原因为 CMAudioFormatDescriptionCreate 的 Swift API 参数标签不匹配；自动化测试未运行。修复提交使用 asbd/layoutSize/layout 标签，并加入共享 synchronizer AAC sample worker，其 CI 尚未完成。AAC 真机输出、长时间音画同步与中断恢复仍未验收。


### PlaybackEngine contract（2026-12-08）

当前代码已实现 `PlaybackEngine`、`PlaybackSeekableEngine` 与 `DisplayTickPlaybackEngine` 能力协议；`AVPlayerEngine` 包装现有 AVPlayer，`CustomMP4Engine` 组建共享 synchronizer 上的 VideoToolbox 视频与 AAC 音频 pipeline。PlayerManager 会经 `PlaybackEngineRouter.route(...)` 按内容类型和 Playback Lab 策略决定是否激活 custom engine；progressive MP4 路由不再由固定的 false eligibility 阻断。

`CustomMP4Engine.seek(to:)` 已通过 generation 与单 worker 实现 latest-request-wins 排队，seek 重建后沿用队列容量、重新建立 VT 解码 pipeline 并执行 AAC repreroll；停止或引擎失败时会取消尚未处理的 seek。只接受最多一个视频轨道 timescale tick 的片尾舍入容差，其他越界时间不放行。播放调度时间窗按播放倍速 / 显示刷新率计算。长时间源数据等待有独立 buffering watchdog，不改变原有播放时钟卡死契约。

PiP content source 在 custom display layer 挂载后预建并持有，但不会自动启动；系统暂时不允许 PiP 时保留 session 并报告可用状态。背景/前台、音频中断与内存警告改为状态驱动处理。上述代码路径的编译和自动化回归以当前分支 CI 为准；具体 iOS 15 真机 PiP、后台续播、音画连续性仍必须真机验收。
