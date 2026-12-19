## 2026-12-19 · v1.0.80 · 全量审计稳定性与诊断收口（Build 80 · iOS 15.0+；正式 Release 已核验）

- F1：发现/排行榜/新剧/搜索使用 footer 视口可见性，不再因为非懒加载 VStack 首屏挂载而无限后台翻页；播放器展示期间禁止分页。
- F2：前台恢复先检测 SampleBuffer renderer 的 failed/flush 状态；先 Flush/重建 VT，10 秒内最多重试两次，持续失败时合并回退 AVPlayer；保留用户暂停/恢复意图。
- F3/F5：Seek 预览兼容自研核的 currentAsset；自研 seek 失败后回退成功就直接返回，避免第二次 seek 和错误的位置更新。
- F4：连续空 Range 窗口折叠；兼容日志回放保留历史 ISO-8601 时间；LIVE SNAPSHOT 不重复倾倒旧 Range/弹幕 Gate 记录；设置页诊断模式标签可观察刷新，导出前清理旧临时文件。
- F6：中断的亮度滑动手势重新投递自动隐藏提示；F7：接力 ready/waiting/failed 日志增加有效远端 endpoint；F8：moov box 只构造一次字节数组。
- 新增历史时间戳单测与回归门禁。已核验源码提交/tag 目标均为 `44e6e87cf3e7b2549504e8503936faf9d99a9eb2`；[Actions Run #50441549865](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/50441549865) 的 `test-and-build` 与 `publish-release` 均 `success`；正式 Release 为 https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.80（`draft=false`、`prerelease=false`）。实际 IPA 元数据确认版本 1.0.80 / Build 80 / 最低 iOS 15.0 / arm64；IPA SHA-256 `35a9782fdef2df9fd07944c92c4d5e7ce869b00e6fdeb208a78a2db0036f7006`，七项资产全非空，清单六项 SHA 校验全部通过。真机安装、播放、PiP/后台恢复、内存压力和跨端接力仍待实机验收，不能由 CI 推断通过。

---

## 2026-12-19 · v1.0.79 · BEIXIAOGUO_DIAG_V1 统一诊断中心（自动化 CI 已通过，正式 Release 由本次流水线生成并核验）

- 诊断中心采用 compact / detailed、七个独立环形缓冲和五个场景预设；每域内存容量 200 条，导出最近 25/150 条并报告 dropped 计数。
- 旧 AppModel.diagnostics、danmakuGateTimingRing、PlayerManager.playbackTelemetryReport 保留；通过回调把新增与旧 telemetry 同步分类进结构化域，不替换现有数据通路。清空动作也清除旧事件数组、弹幕 Gate 环和播放器时序环。
- 设备快照含设备代号、系统版本、物理 RAM、phys_footprint、刷新率、温度状态、VideoToolbox H.264/HEVC 硬解能力、局域网接口地址和 utun 状态。手动导出不做全局 URL/TXT/设备 ID 字段遮盖，避免丢掉排障所需证据；日志仍是本机缓存，不自动上传。
- 接力域覆盖 Bonjour 浏览状态与 TXT 键值、设备信息探测成功/失败、发送端连接等待/就绪/失败与 ACK、接收端注册/监听/入站连接/协议 ACK；播放器菜单和设置页共用统一报告格式。
- 发现/排行/新剧在 player.isPresented 时不再启动后台分页。
- 版本目标 1.0.79 / Build 79，最低部署 iOS 15.0。自动化 CI、发布资产与真实设备接力验收以本次提交后的实际结果更新，未通过之前不宣称已验收。

---

## 2026-12-19 · v1.0.78 Bonjour/TXT 发现与 IPv4 接收端加固（提交后 CI/Release/真机验证待确认）

- 版本目标：Marketing Version 1.0.78 / Build 78；最低部署目标 iOS 15.0，SDK 仍精确锁定 openhongguo v1.1.3。
- 修正 `NWBrowser` 的 TXT 元数据订阅与 Bonjour 服务类型；解析字符串/数据 TXT 条目并按大小写无关的键查找，刷新时保护已 hydrate 的真实 ID/型号。
- 接收监听强制 IPv4、禁用 Peer-to-Peer/AWDL，报告 Bonjour 注册和 NWListener `.waiting/.ready/.failed` 状态。SwiftUI `.inactive` 不再结束监听，仅应用进入后台或接力接收开关关闭时停止。
- 设备探测改为 3.5 秒有界等待并保留网络等待原因；发送失败保留发现列表便于重试。MP4 顶层 box 扫描设 100,000 上限；StreamLoader 取消后不再尝试下一个镜像。
- 自动化静态门禁新增 Bonjour/TXT、IPv4/注册状态、刷新合并、inactive 生命周期、重试、box 上限与取消后换源检查。
- 本记录是源码变更摘要，不表示 CI 或正式 Release 已成功；iOS 15.7/16.1 真机上的本地网络授权、Android 发现与双向音画接力仍须实测。

---

## 2026-12-18 · v1.0.76 通用接力协议移植（源码提交，CI/真机验证待确认）

- 在 `BeixiaoguoCore/HandoffProtocolV1.swift` 集中定义协议字段和边界：独立 `device_info/device_info_ack` 查询；播放请求/回执使用同一 `transferId`；型号、厂商、deviceType、platform、appName/appVersion、编号、剧名、集数和毫秒进度采用统一字段。
- `PhoneHandoffReceiver` 现在可无副作用响应设备信息查询；播放接收端仍调用原有 PlayerManager 入口，只有 handler 返回真实成功后才回复 `state=playing`。重复 transferId 回 `accepted=false/state=duplicate`。
- `TVHandoffManager` 先独立探测对端信息，再发送带发送方身份和剧名的播放命令；校验对端 deviceId、transferId 和播放状态。发现列表会用 TCP 元信息补全缺失的 TXT 字段，UI 增加 tablet 分类。
- 当前实现已提交到 main 后，必须通过本版 Actions 的 iOS 15 API 门禁、Swift 单测、Simulator/Device 构建和 IPA 校验；此记录不表示 CI 已绿，也不代表手机/电视真机已互通。

---

## 2026-12-17 · v1.0.70 正式发布核验（Build 70）

- 发布基线提交：`main` / tag `v1.0.70` 均已远端核验；正式 Release tag 精确指向已测试提交 `c7d7cb571f19221ad82cea16fdd69536fa42ffa1`。Release：https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.70（`draft=false`、`prerelease=false`）。
- GitHub Actions [Run #49989349290](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/49989349290)：`test-and-build=success`、`publish-release=success`。iOS 15.0 API 门禁、Swift 单测、真实匿名 SDK smoke test、Simulator Release、设备 Archive、IPA packaging/metadata verification 和 artifact upload 均通过。
- 版本元数据：Marketing Version 1.0.70 / Build 70；最低 iOS 15.0；SDK `openhongguo v1.1.3`。
- IPA 下载：<https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/download/v1.0.70/Beixiaoguo-iOS-15.0-v1.0.70.ipa>
- IPA 实际元数据：Bundle ID `com.xiaobei206.beixiaoguo`，显示名 `贝小果`，版本 `1.0.70`，Build `70`，MinimumOSVersion `15.0`，平台 `iPhoneOS`，架构 `arm64`。IPA SHA-256：`ff30397f1c13c5ab2607e57d44019387db037f1afb4162c3137c5f2680038db3`；已经从下载的 Actions artifact 实际重算并与 `SHA256SUMS.txt` 及 GitHub API 资产 digest 对照，匹配。
- 七项 Release 资产全部存在、非空：IPA 7,446,218 bytes；Device Archive ZIP 12,668,535；Simulator app ZIP 14,142,315；INSTALL.md 7,231；IPA-STATUS.txt 259；RELEASE-NOTES.md 1,607；SHA256SUMS.txt 554。SHA256SUMS 六条重新计算全部通过；manifest SHA-256 为 `86eefea419794f86b15a6a03384d70aa8b2ce74dd3c2b764024d366dcc62756c`。
- IPA 是 CI 未签名包；SideStore 必须使用用户 Apple Account 重新签名。iPhone 真机上的安装、播放、方案 A/B 音画交接、跨季自动续播、PiP、前后台恢复和内存压力仍**待实机验收**，不从 CI 结果推断通过。
- 当前分支要求：直接在 `main` 工作，无 PR；后续发现问题按新的版本和新 Release 处理，不覆写 `v1.0.70` tag。

---

## 2026-12-09 · v1.0.61 倍速浮点精度显示修复（Build 61）

- 基线：main `217d8b277b07ada2b2b6982834433e55410ffe86`（v1.0.60，已正式发布）。本版不改写 v1.0.60 tag。
- 根因：`PlayerScreen.playbackRateText(_:) ` 对非整数速度直接调用 `String(Float)`，存在显示 `0.90000004` 一类二进制浮点尾数的可能；诊断页另有一处直接插值 `player.speed`，Slider getter 也直接回读 Float。
- 新增共享 `PlaybackSpeedFormatter`：播放速度在应用前按 0.01 档规范化；所有 UI / 诊断速度标签最多显示两位小数并移除多余尾零，保留 `0.75×`、`1.25×` 等精确档位；滑杆读取规范化的 Double 值。
- 更新 PlayerManager 的主要速度诊断字段，避免调试文本继续泄漏原始 Float 尾数；播放引擎接口仍使用 Float，不改时钟、解码或调速算法。
- 新增 formatter 单元测试，并在 `scripts/check-ios15.sh` 增加回归门禁；版本元数据提升至 Marketing Version 1.0.61 / Build 61，最低部署目标仍为 iOS 15.0。
- 本条提交后的 CI、模拟器构建、设备 Archive、IPA、tag、GitHub Release 与七项资产核验须按远端工作流逐项回填；真机安装、连续变速与画面布局稳定性未验证。

---

## 2026-12-08 · v1.0.60 常用倍速 + 0.1× 精细调速（Build 60）

- 基线：main 232fb80c4956a33710c8d0dd013b5075506148cf（v1.0.59 源码提交；该版 CI 当时仍在构建）。本版提升版本至 1.0.60 / Build 60，延续 2.5×。
- PlayerScreen 的横屏/竖屏倍速按钮和“更多 → 倍速”统一打开紧凑调速面板；面板不超过约 248pt 宽、约 230pt 高，避免整屏弹窗。
- 常用按钮：1×、1.25×、1.5×、2×、2.5×、3×；精细 Slider 范围 0.5×–5.0×、step=0.1；另有 ±0.1× 控件。选常用档位/拖动时不自动关闭面板。
- 所有调整继续调用 PlayerManager.selectSpeed(Float)，AVPlayer 与 CustomMP4Engine 现有 0.5×–5.0× 校验允许这些速度；未改解码、媒体时钟、Seek、暂停/恢复或长按临时 2× 锁定逻辑。
- 更新 scripts/check-ios15.sh，校验快捷档位、0.1× Slider、增减控件和调速面板存在；更新 README、.release-version、project.yml。最低部署目标保持 iOS 15.0。
- 1.0.59 旧工作流与 1.0.60 本版工作流按 main 分支 concurrency 顺序执行；本条的 CI、IPA、tag、Release URL 和资产摘要须待本版工作流完成后回填。真机 0.1× 调节、2.5× 连续播放、音画同步与长播仍未实测。

---

## 2026-12-08 · v1.0.59 新增 2.5× 播放倍速（Build 59）

- 基线：iOS 15.0 客户端 main bce47de2faaff827545f704f6890030f705b5d9d（v1.0.58）。
- 在 Beixiaoguo/Views/PlayerScreen.swift 的共享倍速数组中，在 2× 与 3× 之间加入 2.5×；横屏顶栏菜单、竖屏倍速胶囊与“更多 → 倍速”都从该数组生成。
- 已核对现有速度通路：PlayerManager.selectSpeed(_:) 接受正的有限 Float；AVPlayerEngine 与 CustomMP4Engine 均校验 0.5×–5.0×，因此 2.5× 可直接走现有播放时钟/速率逻辑，不新增特殊分支。
- 同步修改 scripts/check-ios15.sh 的固定数组门禁；版本元数据提升至 Marketing Version 1.0.59 / Build 59，最低 iOS 15.0 不变。
- 本提交触发正式 publish-release 流程；当前状态：源码提交后 CI、构建产物、tag、Release 与资产远端核验均待本轮 Actions 完成后回填。真实设备安装与 2.5× 长播验收仍待用户 iPhone 实测。

---

## 2026-12-08 · v1.0.56 发布推进：同步 openhongguo v1.0.8

- 发布目的：为 iOS 15.0+ 客户端升级自有 openhongguo Swift Package，从精确版本 1.0.7 更新到 1.0.8。SDK v1.0.8 包含 HEVC VPS/DPB 感知的 level 归一化修复。
- 版本基线：Marketing Version 1.0.56 / Build 56；更新 `.release-version`、`project.yml`、`BeixiaoguoCore/Package.swift`、iOS 15 兼容检查及 SDK 版本步骤名称。最低部署目标仍为 iOS 15.0，Bundle ID 不变。
- 不改动 App 的 Sample Buffer 播放状态机、VideoToolbox/AAC、共享时钟、暂停/恢复、Seek 或倍速逻辑；v1.0.55 的弹幕 Renderer 几何修复与生命周期诊断继续保留。
- 已正式发布并从 GitHub 复核：提交 `1107e1130ebf14ee98e16765cb3a508c333a4649`；tag `v1.0.56` 的 target SHA 与该提交一致；https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.56（非 draft、非 prerelease）。
- GitHub Actions [Run #47943530266](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47943530266) 的 `test-and-build` 与 `publish-release` 结论均为 `success`；publish 日志明确验证 tag 和 7 个必需资产。
- IPA 实测元数据：Bundle ID `com.xiaobei206.beixiaoguo`，名称 `贝小果`，Marketing Version `1.0.56`，Build Number `56`，MinimumOSVersion `15.0`，arm64；IPA SHA-256 `968ddb971035fe102989e2440d462dce7f577a30dcab7fc941ab42e461169833`。SHA256SUMS 六项逐一重新计算匹配，manifest SHA-256 `14fe02dfac544c7403b66a6baf60786a0c9c23ec20f1a743298bb1ce5efd909a`。
- Release assets：IPA（7,151,922 bytes）、Device Archive（11,816,895）、Simulator app（13,340,599）、INSTALL（5,444）、IPA-STATUS（259）、RELEASE-NOTES（1,130）、SHA256SUMS（554）；所有资产均非空。
- IPA 未签名，需由 SideStore 使用用户自己的 Apple Account 重新签名。iPhone 11 / iOS 15.7 与 iPhone 13 Pro Max / iOS 16.1 的安装、HEVC 播放、弹幕显示/时钟绑定、暂停/倍速/Seek 和连续切集同步仍未实机验收。
- 真机验收仍待用户设备执行：iPhone 11 / iOS 15.7 和 iPhone 13 Pro Max / iOS 16.1 的安装、HEVC 播放、弹幕显示/时钟绑定、暂停/倍速/Seek 与连续切集同步。

---

## 2026-12-07 · v1.0.53 候选：iPhone 11 竖屏满高视频弹幕未挂载

基线：v1.0.52 发布提升提交 `039a152d68ad514e948c9da6ea15e4ee68b89a9a`。用户确认无弹幕日志来自 Build 52 的 ACTION 诊断，不按旧包处理。

- 从 Build 52 的 PlayerScreen 源码确认：Gate open 之后还存在第二层布局条件；竖屏时只有 `playerVideoRect.minY >= portraitDanmakuTop + 96` 才创建 DanmakuOverlay。对占满竖屏高度的 9:16 视频，该条件不成立，Overlay 不会创建，因而不会触发 `makeUIView`、`DANMAKU_CLOCK_BIND`、`DANMAKU_RENDER_TICK` 或 `DANMAKU_RENDER_EMIT`。旧的 `danmakuRender=transition-wait-kept-closed` 可能只是上一阶段保留的最后状态，并不能单独证明 Gate 最终仍关闭。
- 修复策略：保留 letterbox/短画面在视频上方显示的原布局；如果顶部放不下完整 96pt 弹幕带，就把弹幕带放进视频画面内部的安全顶部（避开双行顶栏）；不再因为 minY 条件跳过整个 UIViewRepresentable。
- 新增挂载 placement 诊断，以及静态回归门禁，验证 inside-video-top 兜底路径存在。
- 严格不改 BeixiaoguoPlaybackCore、音视频 Renderer、解码、共享时钟、暂停/恢复、倍速或 Seek。
- 当前为 Build 53 候选，精确提交 CI、IPA/Artifact 与 iPhone 11 / iOS 15.7 真机显示验收待验证。Build 52 的 Run #342 / v1.0.52 正式发布任务使用其原始提交，不由本候选替代。

---

## 2026-12-07 · v1.0.52 弹幕门控 / 渲染时钟修复（Build 52 · 正式发布提升）

基线：main 691d1dfef253ac8ca4462e5c11290cba40b32836（v1.0.51）。PR #3 已合并，合并提交 `896c36ce9effa34cc52d4fe3f349bcbd404598b5`；PR CI Run #340（`47757089895`）对 PR head `fe957408ec09f7d0bbfcaa0413390837f7ce1a12` 的完整构建与测试全部通过。当前 main 发布提升会再次验证合并后的精确提交；只有 `test-and-build`、`publish-release` 与 GitHub Tag/Release 七项资产校验均成功后，才记录为正式发布完成。真机验收边界仍保持明确，不把 CI 当作设备验证。

- 已确认旧 PlayerScreen 切集等待 Task 使用实例内 episodeTransitionGeneration，页面 onDisappear 未取消该 Task；timeout 读取当前 PlayerManager session，却使用闭包捕获的旧 target episode ID，因此会把旧页面状态写进共享 Gate 诊断。该 timeout 分支本身没有把 episodeTransitioning 重新赋值为 true；关键修复是取消旧 Task、token/session/episode/generation 全量隔离，并禁止 timeout 再执行 Gate 评估。
- 已确认快照中的弹幕时间实际来自当前 PlaybackMediaClock，而时钟 ID 来自单独缓存的 last-bound 值；原 UNBOUND 与 32 µs 差值不能证明 UIView 的实际绑定。DanmakuDrawingView.sourceClock 改为强引用，完成 update(clock:) 后再记录绑定，并在替换/销毁时记录解绑；首个 CALayer 真正创建时记录 DANMAKU_RENDER_EMIT。
- 无 state= 的 rect/layout 上下文现在只写 DANMAKU_OVERLAY_CONTEXT，不覆盖最新权威 Gate 状态，也不再制造 current=unknown 状态跳变。
- 严格不修改 BeixiaoguoPlaybackCore：无解码、视频/音频 Renderer、同步器、媒体时钟、pause/resume、倍速或 seek 改动。
- 回归测试覆盖旧 token/session/episode/generation 和首帧提交后 timeout 必须失效。PR CI 已通过；PR artifact ID `16033970378`（Run #340）已保存。正式发布构建正在 main 执行，最终 tag、Release URL、main SHA 与资产摘要须在 workflow 成功后回填。iPhone 11 / iOS 15.7 的可见弹幕及暂停、1×↔5×、拖动同步仍须真机验收。

---

## 2026-12-07 · v1.0.51 P0 状态机修复 / CI 已通过

- 最终验证提交：575b1d810d25586dfcf03e3d2894f08d5700dde5。
- GitHub Actions #335：47742214328，结论 success；静态检查、SwiftPM 确定性单测、真实匿名 SDK smoke test、iOS Simulator Release、iOS Device Archive、SideStore IPA 打包及 ZIP/Info.plist 校验全部通过。
- 已生成 Actions artifact：beixiaoguo-ios-15.0-release（artifact ID 16027290648）；其中包含 IPA、Simulator app、xcarchive、INSTALL、RELEASE-NOTES 与 SHA256SUMS。
- IPA：Beixiaoguo-iOS-15.0-v1.0.51.ipa；SHA-256：30494bd8b3e4f0ad140b5808a42e7ec7892f97ecb34157a8b9e23f831d20df9a；Bundle ID com.xiaobei206.beixiaoguo，显示名称 贝小果，MinimumOSVersion 15.0，arm64，未签名，需 SideStore 用用户 Apple Account 重签。
- 正式 Release job 在 #335 被跳过：本次 push commit message 未满足工作流 publish-release 条件。发布前需在 main 推入包含 publish-release 的提交，让工作流重新构建并由 publish-release job 创建 tag/release；不得把 Actions artifact 称作 GitHub Release。
- 真机验收未完成：iPhone 13 Pro Max / iOS 16.1 和 iPhone 11 / iOS 15.7 尚未安装和执行播放、暂停、四档倍速、连续切集及弹幕同步测试。AirPlay、PiP、后台恢复和注入时钟停滞也未做真机验收。

---
## 2026-12-07 · v1.0.51 P0 状态机修复候选（Build 51 · iOS 15.0+ · 未正式发布）

基线：合并 v1.0.51 弹幕诊断 PR 后的 main `467c1e37f63be322550e29c2a3344638d152a0cd`。本条记录覆盖该基线之后的本次代码改动；CI/真机验收结果须在构建完成后回填，不得把静态检查或模拟器构建当作目标设备验收。

### P0-1 · 自研引擎暂停/恢复

- 根因确认：`CustomMP4Engine.resume()`会进入 `startPlaybackClockIfReady()`，但原逻辑以 `!video.isClockStarted` 为唯一启动条件。第一次启动后该标记保持 true；手动暂停把同步器速率降至 0，之后恢复因 guard 提前返回，导致 synchronizer 继续 0 速。
- 恢复现在由明确 Play 命令触发，在引擎状态锁内校验当前 engine、首帧入队、AAC primed、用户暂停/seek/EOF、最新 requestedRate 与 synchronizer 实际速率；若时钟已启动但实际为 0，执行底层 `video.resume()`，复用现有队列与媒体时间，不重新 enqueue、不无故 flush。
- `setRate()` 在用户暂停期间只更新请求速率和解码前视窗口，不构成恢复命令；Pause/Resume/Seek 通过 control generation 串行化，阻止迟到的 display tick 反向启动时钟。
- PlayerManager 的 Pause/Resume/Toggle 依据 active engine 路由，不再以 AVPlayer item/rate 推断自研引擎状态；UI 的播放意图立即响应，并新增命令前后状态与媒体时间日志。

### P0-2 · 启动与运行期 watchdog 分离

- 独立 250ms 异步 Startup/Playback Stall 观察器。启动阶段只验证 firstFrameCommitted 与音频 priming；用户暂停、Seek 和显式数据源等待不计入启动/停滞超时。
- 只有 Manager 上报组合条件成立的 firstFrameCommitted 且音频完成 priming 后，Startup 阶段才标记成功并转入运行期媒体时钟推进验证；Resume/Seek/缓冲恢复给予 2 秒宽限，随后按媒体时钟真实推进判断。EOF、暂停、Seek、requestedRate≤0、Range 样本读取等待不触发 stall fallback。
- 控制代数校验 fallback，避免 Resume 后立即 Pause 时旧检测结果回退新会话；Startup timeout（首帧未完成组合提交）与运行期 stall 分别映射为 `customEngineStartupFailed` / `customEnginePlaybackStalled`，不再误报为启动初始化失败。
- 音视频 Range 样本读取阶段分别暴露等待状态，作为已识别 buffering 条件；watchdog 在 stop/stopAndWait/failure 时取消。

### P0-3 · firstFrameCommitted 与 Danmaku Overlay Gate

- iOS 15.0+ 统一 `firstFrameCommitted` 工程状态：当前 session 的有效首帧已 enqueue、`AVSampleBufferDisplayLayer.status == .rendering`、`error == nil`、UIView 已附着 window、bounds 非零，并且对应 CATransaction 布局提交完成后才发布。
- CATransaction 仅作为图层布局提交边界；CADisplayLink 仅是辅助重评估事件；不声称物理 scan-out 完成，也不依赖私有 API 或 iOS 17.4-only 的 `isReadyForDisplay`。
- Overlay Gate 校验启用状态、首帧提交、window/bounds/layout、loading、切集状态、sessionID、episodeID、generation。loading=true 时保留已提交帧；loading=false 再评估；普通 Pause 不重置首帧；切集必须换 session/engine 身份。旧回调无法污染新集。
- 移除切集 600ms 无条件放行；加载超过诊断等待窗口时保持门控关闭，不伪造首帧成功。实际加载错误才清除切集遮罩。
- DanmakuOverlay 绑定 active PlaybackMediaClock；诊断比较 danmakuClockID/playbackClockID，并在顶部快照实时采样 clockTime/clockRate。

### 回归与交付状态

- 新增纯策略测试：已启动但同步器 0 速时必须恢复；requestedRate 1×/2×/3×/5×；10 秒用户暂停不触发 stall；启动暂停门控；buffer/EOF/seek 排除；首帧组合条件；Gate 保留 loading 前的 firstFrameCommitted 并拒绝 stale identity。
- 更新 `scripts/check-ios15.sh`，以新状态机与提交式首帧逻辑为准，不再要求旧的 displayTick/ready 回调。
- 当前仍需完成：GitHub Actions 主分支 CI、SwiftPM 自动化测试、模拟器 Release / Device Archive / IPA 构建核验；iPhone 13 Pro Max / iOS 16.1 与 iPhone 11 / iOS 15.7 真机回归尚未执行，不能标为通过。
- 这是一版修复候选，未创建正式 v1.0.51 Release；CI 产物若生成，仅作为待真机验收的测试构建。

---

## v1.0.48 / Build 48 — HE-AAC v1/v2 CoreAudio negotiation

- Base: v1.0.47 `ff07569e023b2bd87159ffe28a7b0b0e2b755989`; retain all v1.0.47 1× startup, seek, readiness-race and zero-rate watchdog fixes.
- iPhone 13 Pro Max / iOS 16.1 diagnostic showed `AudioSpecificConfig [EB 8A 08 00]` rejected as AOT 29, causing CustomMP4 engine initialization to fail and AVPlayer fallback. The same report shows cumulative AVPlayer droppedVideoFrames increasing to 55 during 3× playback; this is observed telemetry, not an exact rendered FPS measurement.
- Parse explicit AOT 5 (HE-AAC v1) and AOT 29 (HE-AAC v2): track core sample rate/channel configuration separately from SBR/PS output rate/channels and read the nested core AOT. Core decoding remains AAC-LC (AOT 2); PCE, unknown object types/extensions and unsupported core codecs remain fail-closed.
- Parse AOT 2 post-GASpecificConfig `0x2B7` SBR and optional `0x548` PS sync extensions. For SBR/PS, use `AudioFormatInfo` + `kAudioFormatProperty_FormatList` with the complete MP4 ES_Descriptor cookie to obtain CoreAudio's ASBD; validate AAC format ID, output rate, channels and frames-per-packet. Reject noErr with zeroed or mismatched ASBD.
- Keep `CMAudioFormatDescription` magicCookie as the complete `esds` descriptor hierarchy after removing only the 4-byte FullBox version/flags prefix. Do not replace it with raw ASC. Keep sample-table PTS/duration authoritative rather than recalculating from output sample rate.
- Added tests for AOT 5, the device's AOT 29 ASC, implicit SBR/PS sync extensions, CoreAudio format-list resolution, full ES_Descriptor retention and HE-AAC v2 AudioConverter cookie acceptance. CI/Archive do not prove real iPhone speaker output or long-run A/V sync; verify the affected episode at 1× and 3× on iOS 16.1.

## v1.0.47 / Build 47 — AAC, first-frame seek timing, readiness race and rate-independent watchdog

- Keep the published v1.0.46 immutable. This v1.0.47 candidate combines the original AAC/VBR hardening with the new iPhone 13 Pro Max / iOS 16.1 P0 fixes.
- AAC CoreMedia magic cookie uses the complete \`esds\` ES_Descriptor payload after removing the 4-byte FullBox version/flags prefix. VBR access units carry \`AudioStreamPacketDescription\`; DTS remains invalid and sample-table PTS/duration remain explicit. \`AudioConverter\` cookie acceptance and packet-description fields are covered by tests.
- Separate runtime \`maximumLead\` from startup \`primingTarget\`: at most 250ms media lead for startup. If the paused audio renderer refuses another packet after at least one AAC packet was successfully queued, mark audio primed immediately so the shared clock can start and drain the renderer. Initial media time skips non-presentation-range edit-list preroll.
- \`MP4SeekPlan.targetPresentationTime\` is the selected target frame PTS. Seek video clock, discard cutoff and audio pipeline anchor are aligned to this exact PTS. During startup, if a safe decoded frame exists but the 60Hz scheduler rejects it because it lies beyond the current +16.7ms VSync horizon, enqueue the first ready frame and pin the shared clock to that frame's PTS.
- Fix asynchronous \`PlayerLayerView.configureSampleBufferLayer\` false-ready notification: it must not overwrite readiness after the layer is reported ready or enters \`.rendering\`. An accepted first-frame enqueue is also a ready signal on iOS 15/16. Only expose \`sampleBufferDisplayLayer\` to SwiftUI after engine start and any saved-position seek succeed.
- Use a rate-independent three-second watchdog: while the user has not paused and a seek is not active, fail over if media time does not advance by 50ms within three seconds, whether synchronizer rate is zero or nonzero. Include \`hasEnqueuedFirstFrame\`, \`audioIsPrimed\`, submitted video, decoded queue, submitted AAC, audio renderer state and synchronizer rate in the failure details.
- VT decode-ahead remains capped by actual queue slots; PiP progress/status stays synced and progress is saved; danmaku at media time zero uses a positive Core Animation beginTime.
- Deterministic CI covers seek target PTS, a first frame 30ms beyond a resume time, 250ms priming, paused renderer backpressure, watchdog timeout and static UI readiness-race assertions. CI and Release assets are not evidence of real-device speaker output or smooth 3×/5× playback; explicitly validate 1× resume, 0:00, 3×, seek, audio, danmaku, and PiP on iOS 16.1 and 15.6.


## v1.0.46 / Build 46 — Sample Buffer clock startup and danmaku refresh

- Current base confirmed from v1.0.45 main at `f672663587cea390f2261ee0cceae47a8df9047e`. User-reported iPhone playback stalling at 0:00 and missing danmaku are treated as device bugs, not as validated fixes from build success alone.
- Set `AVSampleBufferRenderSynchronizer.delaysRateChangeUntilHasSufficientMediaData = false` because the custom engine performs its own bounded pre-roll and starts only after first video frame plus AAC priming. Increase AAC initial wall-clock pre-roll from 340ms to 500ms.
- Explicitly activate `AVAudioSession` before custom MP4 engine setup and when resuming that path after foreground/audio interruption. Poll audio renderer failure both during audio queue waits and each display tick; report audio/display renderer states and the synchronizer timebase time.
- Add a 2.5-second media-clock non-advance guard while playback is actively running. A gap longer than 500ms between display ticks resets the guard baseline to avoid false fallback when the UI/display link is temporarily inactive or transitioning to/from PiP.
- AAC access units keep the parsed AudioSpecificConfig (ASC) as the CoreMedia magic cookie; do not substitute the complete MP4 ESDS descriptor. Emit AAC access-unit DTS as `.invalid` while retaining mapped PTS/duration. Allow only bounded all-zero ASC tail padding; non-zero SBR/PS or unsupported object-type configurations remain fail-closed, with ASC hex included in the error for diagnosis.
- DanmakuOverlay now uses value-type clock identity/generation/revision/enabled tokens so SwiftUI observes meaningful overlay changes without subscribing to the high-frequency playback position. Re-anchor when attached to a window and leave additional margin for text/shadow rasterization.
- Added unit coverage for synchronizer immediate-rate configuration, invalid AAC DTS, zero ASC padding and hex-rich ASC rejection; updated expected startup pre-roll to 500ms.
- Required validation after commit: `check-ios15.sh`, SwiftPM tests, live anonymous SDK smoke test, Simulator Release build, device Archive, and unsigned SideStore IPA package. The publish workflow alone is not proof of hardware decode, audio output, real-video timeline progress, PiP behavior, or 120Hz visual smoothness; repeat on iPhone 13 Pro Max / iOS 16.1 and the iOS 15.6 target before declaring device acceptance.

## CENC integration fixture correction

- The prior fixture commit had a missing closing parenthesis in the second MP4 movie-box construction call; fixed before release.
- The CENC fixture now encrypts each sample with AES-CTR and the exact per-sample IVs encoded in senc, then verifies Layout.decrypt restores the original payload through MP4SampleTableDemuxer, not just the normalized stsd header.
- The earlier Runs #271/#272 failed during Swift compilation due the missing parenthesis and an over-complex Data concatenation expression. They are preserved as failed history; the new release-triggered CI must pass from scratch.

## v1.0.44 CENC fixture CI correction

- Run #272 (`47644027862`) failed at compile time in the new protected MP4 fixture: both `makeMovieBox` calls were missing closing parentheses, and one concatenated `Data` expression exceeded Swift's type-checker budget.
- Fixed both call sites and assembled the sample-table payload using explicit `Data.append` operations. Run #276 / later full Build 44 workflow must validate the correction; the failed run remains part of history and is not hidden.

## v1.0.44 / Build 44 — CENC engine eligibility and smooth danmaku clock

- Root cause confirmed from the iPhone 13 Pro Max / iOS 16.1 report: `activateCustomMP4EngineIfEligible` rejected every protected stream before `CustomMP4Engine.open(source: loader)` using `loader != nil && !isProtected`. The CENC `Layout.decrypt` implementation patches `encv/enca` sample entries to the `frma` codec FourCC, renames `sinf/senc/saiz/saio/pssh` protection metadata to same-size `free` boxes, and decrypts sample payloads in memory. `StreamLoader.read` returns those transformed bytes.
- The preflight protection veto was removed. Progressive MP4 with a loader now reaches the real demuxer; unsupported schemes, malformed/residual protected entries, unsupported codec/container/sample tables still fail closed through `CustomMP4Engine.open` and preserve AVPlayer fallback. Added a deterministic integration fixture that decrypts a synthetic CENC `encv` file with `Layout.decrypt` and verifies `MP4SampleTableDemuxer` sees `avc1` and its `avcC` configuration.
- Danmaku already used `CADisplayLink` and `CATextLayer`, but sampled `mediaClock.currentTime` every frame and directly assigned positions. It now advances from `(anchorMediaTime, anchorHostTime, rate)` and only reanchors on rate changes or >80 ms clock drift; Core Animation implicit actions are disabled while updating layers.
- This is a code/CI candidate only until the exact Build 44 workflow passes. Real Hongguo CENC episodes, actual hardware decode, and 1×/2×/3× 60 fps danmaku still require iPhone 13 Pro Max / iOS 16.1 verification; do not claim hardware acceptance from CI.

## v1.0.43 / Build 43 — release promotion

- Release metadata is synchronized to `1.0.43` / Build `43` in `.release-version`, `project.yml`, README and the publish workflow Release Notes.
- The commit message for the promotion is intentionally `publish-release` gated. The formal tag/release is not considered published until the `publish-release` job succeeds and GitHub shows tag `v1.0.43` at the exact promotion SHA with the IPA, Archive, Simulator, INSTALL, RELEASE-NOTES and SHA256SUMS assets.
- Do not reuse any v1.0.42 or earlier workflow Artifact as a v1.0.43 asset. Only the artifact uploaded by the successful workflow run for this release commit is valid.
- Scope: eligible clear progressive MP4 only for CustomMP4Engine; protected/CENC, HLS, DASH, fragmented/unknown formats and unsupported track transforms remain on AVPlayer. Native SampleBuffer PiP is integrated but 3×/5×, 60-second background, PiP switching, continuous seek and hardware fallback remain unverified on user devices.
- P1-2 startup resource reordering, P1-3 sample-index-carrying VideoToolbox callbacks and P1-6 asynchronous decoder lifecycle redesign remain v1.0.44 work.
- Initial repository inspection found `AGENTS.md` and `docs/GPT_HANDOFF_PROMPT.md` return 404 on main; they were not claimed as read.

## P1-5 rotation fixture compiler correction

- Run #263 (`47637431212`, commit `aa156bb1e3cac97baf6ac72ee4842ab377269486`) failed during Swift compilation because the new synthetic tkhd test fixture used one large `Data` concatenation expression that exceeded Swift's type-checker complexity limit.
- Rebuild the same byte-identical version-0 tkhd payload using explicit `Data.append` operations, preserving all header fields, the 3×3 matrix, width, and height.
- Run #264 also exposed the separate iOS-only AVAudioSession availability issue; `c8609ec` wraps those APIs in `#if os(iOS)`. Current full CI run must validate both corrections.

## P1-4 CI portability correction — conditionally compile AVAudioSession observers

- Run #264 (`47637629133`, commit `c195810513ef7136c7afc67087be22baa3f3b6ac`) passed static gates and SDK resolution, then failed during Swift compilation because SwiftPM also builds the shared Core target on macOS, where AVAudioSession is unavailable.
- Keep app-scene background/foreground policy cross-platform, but wrap AVAudioSession observer properties, registration, and notification handlers in `#if os(iOS)`. The macOS test host should not attempt to compile iOS-only audio-session APIs.
- Correct the unsupported-track-rotation diagnostic to interpolate the degree value. Re-run the complete iOS workflow before Release promotion.

## P1-4 lifecycle recovery — integrated, CI pending

- `BeixiaoguoApp` now forwards background/foreground transitions to PlayerManager. A CustomMP4 engine without active native PiP pauses its shared synchronizer on background and resumes only if it was previously playing; active native PiP is left running under its dedicated DispatchSourceTimer.
- PlayerManager observes AVAudioSession interruption and route-change notifications. Interruption begin pauses active playback; interruption end resumes only when the system supplies `shouldResume`. Removing an output device pauses without auto-resuming into the speaker.
- Renderer status and `requiresFlushToResumeDecoding` are exposed by the iOS 15/16 display-layer path and the iOS 17+ sampleBufferRenderer path. Foreground display failure triggers a seek-based generation rebuild: old VT decoder is stopped/invalidation-drained, display renderer is flushed, a new VideoToolbox pipeline and AAC cursor are rebuilt, and the shared clock is re-primed. Failed recovery uses the existing AVPlayer fallback.
- Native PiP keeps its background-safe timer path; PiP pump failure still uses the pre-existing safe AVPlayer fallback. Real PiP interruption/route/background behavior and device renderer-failure recovery remain unverified on hardware.
- Deterministic CI and Simulator/Archive verification are pending for this lifecycle integration.

## P1-5 track rotation and P1-7 audio pitch default — hardening integrated, CI pending

- MP4 `tkhd` parsing now reads the 3×3 track transform matrix, recognizes 0°/90°/180°/270°, and records the rotation on the track. The CustomMP4 VideoToolbox path explicitly supports only 0°; 90°/180°/270° remain on AVPlayer rather than displaying with a wrong aspect/transform. Unknown or non-orthogonal matrices fail closed.
- Synthetic MP4 fixtures now contain a complete version-0 `tkhd` transform matrix and deterministic tests cover all four right-angle rotations and custom-renderer eligibility.
- The custom engine's `systemDefault` pitch option now resolves explicitly to `.timeDomain`; `.spectral` and `.varispeed` remain explicit experiments. This no longer inherits the AVPlayer item's previous audioTimePitchAlgorithm. AVPlayer retains its existing native baseline.
- CI and device verification for this change are pending; no real-device rotation or pitch listening result is claimed.

## P0-5 CI compile correction — renamed internal submit latch

- Run #261 (`47636334684`, commit `c236ac11a5e32b9c61b838404bae13b69d43beef`) passed static iOS 15/API checks and SDK resolution, then failed during Swift compilation.
- The compiler found a name collision between the private stored boolean and the public computed state accessor `hasSubmittedAllSamples`.
- Rename the private storage to `didSubmitAllSamples`; preserve the public API and EOS semantics. Full CI must rerun before marking P0-5 green.

## P0-5 Custom MP4 end-of-stream — implementation integrated, CI pending

- Added an explicit EOS readiness gate with seven independent facts: all compressed video samples accepted, VideoToolbox asynchronous callbacks drained, decoded-frame output queue drained, final presentation frame successfully enqueued, AAC samples submitted, shared media clock at video presentation end, and playback clock advancing. A paused seek at the tail cannot auto-advance.
- Video pipeline marks compressed submission complete before calling `finishAndWait`; it reports decoder drain only after that call returns and the pending callback list is empty. Final frame enqueue and decoded output queue drain are checked independently.
- `CustomMP4Engine.displayTick` evaluates EOS, latches once per timeline, freezes the synchronizer at the sample-table video end, and emits `onPlaybackEnded`. A successful seek/rebuild resets the gate.
- PlayerManager routes AVPlayerItem and custom-engine end signals through one generation + episode-ID guarded handler. AVPlayer end notifications are ignored while CustomMP4Engine owns the timeline, preventing duplicate auto-next. The final episode continues through the existing `nextEpisode()` progress/completion path.
- Fixed tail seek display cutoff: a seek within the final sample duration must retain that final frame even though its PTS precedes the requested clock position. Requested clock time and frame discard cutoff are now separate.
- Deterministic EOS gate tests cover each missing prerequisite, duplicate suppression, reset after seek, and paused-at-tail behavior. CI and real playback validation are pending for this commit; no device EOS claim is made.

## P0-4 CI compile follow-up — fix queued after Run #259

- Run #259 (`47633106619`, commit `05b483be539893b72bf67c9e23573fd828b22521`) passed the iOS 15 static gate and SDK v1.0.7 resolution, then failed in Swift compilation before tests or packaging.
- The compiler reported that `PlaybackEngine.startPlaybackClockIfReady` referenced `VideoToolboxMP4PlaybackPipeline.hasEnqueuedFirstFrame` and `.isClockStarted`, while the underlying values existed only on the private `PlaybackClockStartState`.
- Add public read-only, lock-protected accessors on the video pipeline. This exposes existing state without changing its transition behavior; re-run the full workflow before calling P0-4 complete.

## P0-4 AAC dual-renderer startup and flush serialization — integrated, CI pending

- Reviewed the five dangling AAC candidate blobs against the actual `db79ef68ddaf9fab23b9d87ed10fc6372b2ff6c9` main sources. They were not committed blindly; the candidate changes were merged with additional lifecycle and concurrency corrections.
- `SampleBufferPlaybackClock` now serializes audio enqueue, full flush, partial flush, and automatic-flush recovery on one renderer operation queue. An asynchronous partial flush blocks enqueue and defers subsequent flush operations until completion; automatic-flush notifications are converted to a serialized full flush before the recovery callback runs.
- Seek/stop/rebuild now use a full audio flush. The source-time partial flush remains available only for a caller intentionally preserving earlier queued audio.
- `MP4AACAudioPlaybackPipeline` now supports a bounded paused-clock initial preroll, rate-scaled media lead derived from a 340 ms wall-clock target, renderer backpressure retry, and a shared idempotent stop/full-flush task. Repeated recovery/stop callers await the same flush rather than issuing a later flush that could erase a replacement pipeline's samples.
- `CustomMP4Engine` starts the shared synchronizer only after a video frame is enqueued and AAC has reached its initial preroll target (or EOF); automatic audio flush recovery restarts at the supplied flush PTS, falling back to shared-clock time.
- Deterministic tests cover 0.5×–5× wall-clock lead conversion, invalid rate/window rejection, paused preroll bounds, full flush, and automatic-flush timestamp handling (including missing-key fallback). The new tests and compile/build results are pending the Actions run for this exact commit.
- This does not claim measured A/V drift, complete edit-list priming behavior, uninterrupted device audio, real 3×/5× playback, or hardware PiP acceptance.

## v1.0.42 / Build 42 release gate — 2026-12-06

- Release candidate parent main: `2fff684a999d9430a1f42c66633d83b1adc8086e`; the preceding 20-commit history was checked before this atomic version commit.
- Run #254 (`47624181961`, SHA `2fff684a999d9430a1f42c66633d83b1adc8086e`) is fully `success`: static iOS 15 gate, SDK v1.0.7 resolution/checksum, deterministic SwiftPM tests, anonymous SDK smoke, Simulator Release, device Archive, unsigned SideStore IPA zip verification, and artifact upload all succeeded. This is base-commit evidence only; it is **not** v1.0.42 evidence.
- Run #254 deterministic XCTest output: 63 tests, 1 skipped, 0 failures. The separately invoked real anonymous SDK smoke test executed 1 test with 0 failures. IPA ZIP verification passed; the base artifact's IPA was `Beixiaoguo-iOS-15.0-v1.0.41.ipa` with SHA256 `3cf980e4c25fe6ecce0f7c2a405e6b844b73858d61ee17ea5f7109bf59e5a1a3`. Artifact ZIP ID `15977590480`, not expired at verification; ZIP digest `d0d71b6b9a9fe8343a1ff9141865a2b45c60ab7ad6ae143339807856a3c307a9`. Do not reuse either hash as the v1.0.42 IPA hash.
- Version gates are exact: `.release-version=1.0.42`, `MARKETING_VERSION=1.0.42`, `CURRENT_PROJECT_VERSION=42`; `scripts/check-ios15.sh` enforces these relationships.
- `.github/workflows/ios.yml` publishes only when a push to `main` has a commit message containing `publish-release`; the release job depends on the full `test-and-build` job. This release commit intentionally uses that trigger. Release notes must continue to state that device playback acceptance is pending.
- Startup instructions `docs/GPT_HANDOFF_PROMPT.md` and root `AGENTS.md` were rechecked and both returned GitHub 404 on this main; neither was read. `PLAYBACK-CORE-PLAN.md`, `docs/PLAYBACK-CORE-ARCHITECTURE.md`, `scripts/check-ios15.sh`, workflow and this handoff were reviewed.
- Main-app safety boundary: current formal playback remains AVPlayer as the safe default until iPhone 13 Pro Max / iOS 15.6 and 16.1 device validation. Do not claim end-to-end custom-engine real-device playback, hardware-session proof, actual presented FPS, measured A/V offset, or device-level zero-write behavior without corresponding evidence.
- This v1.0.42 commit's CI and IPA evidence must be recorded from the new run and its uploaded artifact after completion. Awaiting/queued/in-progress is not success.

## CustomMP4Engine sync-sample seek/rebuild — 2026-12-06

- VideoToolbox pipeline now supports starting from a selected sync sample, rebuilding its reorder/lookahead plan from that point, and decoding preroll while suppressing presentation timestamps before the seek target.
- Rebuild reuses the same SampleBufferVideoRenderer only when its synchronizer is identical to the shared clock synchronizer. stopAndWait drains the serial decoder lifecycle queue after invalidation.
- AAC pipeline supports starting from a selected sample index and async stopAndFlush, awaiting its worker before flushing the old timeline.
- CustomMP4Engine seek rebuilds VT from the parser's preceding sync sample plan, restarts AAC from the first in-range sample at/after target, reuses the display layer/synchronizer, and preserves current rate/paused state. Single-flight seek prevents overlapping timeline flushes.
- New seek/rebuild code is not yet covered by commit-specific CI; no real device seek acceptance is claimed.

## PlaybackEngine CI failure — 2026-12-06

- Commit `d9ad467b9e0bab17f15d02a7da3b8eb7d4298c95` triggered Run #233 (`47599586442`). iOS 15 static checks and SDK v1.0.7 dependency resolution passed; SwiftPM compilation failed before tests, and smoke/Simulator/Archive/IPA steps were skipped.
- Compiler diagnostics: `PlaybackEngineKind` was redeclared in `PlaybackEngine.swift`, although the canonical enum already exists in `PlaybackScheduling.swift` with cases `.beixiaoguoPlaybackCore` and `.avPlayer`. This caused ambiguous type lookup and protocol conformance cascades. `CustomMP4Engine` also passed `playbackClock:` to `VideoToolboxMP4PlaybackPipeline` while that initializer did not expose it. Fix reuses the canonical enum/case and adds an optional injected shared clock to the video pipeline. No test was removed.

## PlaybackEngine contract and AVPlayer-safe manager adapter — 2026-12-06

- Added `PlaybackEngine`, `PlaybackSeekableEngine`, and `DisplayTickPlaybackEngine` capability protocols. Added `AVPlayerEngine` and `CustomMP4Engine` facades; the custom facade constructs the progressive MP4 demuxer, shared SampleBufferPlaybackClock, VT video pipeline and optional AAC audio pipeline, and exposes the display layer plus displayTick hook.
- PlayerManager now owns AVPlayer through AVPlayerEngine while retaining its existing public AVPlayer access and all existing playback business logic. `activePlaybackEngine` deliberately remains AVPlayer; `PlaybackEngineRouter` still receives `customEngineEligible: false`.
- Corrected disk diagnostics: policy says no intentional media-body write via RAM Range, but actual observed writes are UNKNOWN until device file-system instrumentation.
- This engine facade commit's Run #233 failed SwiftPM compile due duplicate PlaybackEngineKind and missing video initializer shared-clock argument; exact errors and corrective change are recorded above. CustomMP4Engine does not yet conform to PlaybackSeekableEngine; seek rebuild, UI display-layer attachment, display-link callback wiring, PiP and lifecycle recovery remain outstanding and are not advertised as supported capabilities.

## Shared-clock AAC playback worker — 2026-12-06

- VideoToolboxMP4PlaybackPipeline now accepts an optional caller-owned SampleBufferPlaybackClock; its display layer registers with that clock's synchronizer.
- Added MP4AACAudioPlaybackPipeline draft: reads one AAC sample range at a time, builds its timed compressed CMSampleBuffer, waits for the shared clock to start, queues samples only within a default 250 ms media-time lead window, and retains/retries the same sample on audio-renderer backpressure. Inject the exact same SampleBufferPlaybackClock instance into audio and video pipelines.
- Corrected the AAC CMAudioFormatDescriptionCreate call using the actual Swift-imported CoreMedia labels (asbd/layoutSize/layout) after Run #231's compile failure. The shared-clock worker and tests are included with that fix but remain unverified until their own Actions run completes.
- Remaining audio validation: real AAC MP4 fixtures, 44.1/48 kHz, edit-list priming, renderer backpressure on device, long-duration A/V offset, interruption/background handling and spectral/timeDomain listening comparison. No measured A/V drift or device acceptance is claimed.

## AAC-LC CI failure — 2026-12-06

- Commit `69121dad029f67f5cb32cc43f429d395f2f77c2c` triggered Actions Run #231 (`47598982412`). iOS 15 static gate and SDK v1.0.7 dependency resolution passed. The deterministic SwiftPM step failed during compilation before tests ran; anonymous SDK smoke, Simulator, Archive, IPA and artifact steps were skipped.
- Exact compiler diagnostics in `MP4AACSampleBufferFactory.swift`: `CMAudioFormatDescriptionCreate` Swift import does not accept `streamBasicDescription:`; it requires arguments `asbd:`, `layoutSize:`, and `layout:`. Corrected call uses `asbd: descriptionPointer, layoutSize: 0, layout: nil`. The failure remains a real historical failure and must not be rewritten as success.
- Run #230 (`47598692675`) for commit `d5baed9` has passed SwiftPM tests and SDK smoke but Simulator Release is still in progress; Archive/IPA/artifact steps have not yet started.

## AAC-LC sample construction — 2026-12-06

- Added `MP4AACSampleBufferFactory` to extract DecoderSpecificInfo from the MP4 `esds` descriptor hierarchy, parse AAC-LC AudioSpecificConfig (object type, indexed or explicit sample rate, channel configuration and 960/1024 frame length), create `CMAudioFormatDescription`, copy the compressed access unit into a `CMBlockBuffer`, and create a `CMSampleBuffer` preserving sample-table DTS/PTS/duration.
- Supports a deliberately limited AAC-LC subset. HE-AAC/SBR/PS, PCE channel layouts, core-coder dependent and extension configurations are rejected; descriptor nesting/lengths and payload size are bounded and validated.
- `SampleBufferPlaybackClock.enqueueAudio` now reports renderer readiness/backpressure and callers must retain/retry a sample when it returns false. The actual MP4 AAC read/pacing/enqueue task and long-running A/V sync measurement are not yet connected.
- New AAC factory tests cover AAC-LC 44.1 kHz stereo, 960-frame AAC-LC, timing/payload preservation, malformed descriptors and unsupported profiles. This commit's tests have not yet run in GitHub Actions; record the actual result after the workflow finishes.

## CI validation update — 2026-12-06

- Commit `6a4746519ec08b5d28d3c24abd0ec49f5997b8a5` was validated by Actions Run #229 (`47597891001`): full run conclusion SUCCESS. Job `test-and-build` completed all steps: iOS 15.0 static gate, SDK v1.0.7 resolution, SwiftPM tests (50 tests, 1 skipped, 0 failures), anonymous SDK smoke, Simulator Release, iOS Device Archive, unsigned SideStore IPA packaging/zip verification and artifact upload. `publish-release` was SKIPPED by the workflow's commit-message trigger rule.
- Artifact: `beixiaoguo-ios-15.0-release`, ID `15965797766`, size 30,786,518 bytes, expires 2026-12-20. IPA `Beixiaoguo-iOS-15.0-v1.0.41.ipa` SHA256 `0379f35b67704d4cd7ca3ec92bf80a8d15fadfb393f83d01e93f0efdfddf334b`; archive ZIP SHA256 `d01f041019ee1fac864afbaeb33a46348de5e0fb19da2f7e3e44019993e505cf`; simulator app ZIP SHA256 `9a74fecb32db47a52a2491e9d3e85758cd6650dab865e2f65b00242b81664801`. IPA is unsigned by CI and SideStore must re-sign it.
- This validates compilation/build packaging for the VT video pipeline commit, not end-to-end playback on a real phone. It remains a video-only pipeline not yet wired to PlayerManager/CADisplayLink, AAC audio, seek lifecycle, PiP or automatic AVPlayer fallback. No iOS 15.6/16.1 device acceptance is claimed.
- Earlier Run #228 failure for commit `b8fbb703` remains recorded: SwiftPM compile failed before tests due `Task<()?, Never>` vs `Task<Void, Never>`; corrected in `6a47465` and verified by Run #229.
- `.release-version` remains `1.0.41`; no formal Release was created because M0–M7 is incomplete and the workflow's publish-release commit-message rule was not invoked.
- Next improvement: add decode-order suffix-minimum PTS decode-ahead pacing and keep the sample clock paused until the first frame is accepted by the renderer. These changes are not covered by Run #229 and require their own CI.

## CI follow-up — 2026-12-06

- Commit b8fbb703599079df93a8f3c95a09571afa085626 triggered Run #228 (`47597602425`). The iOS 15 static gate and SDK v1.0.7 resolution passed. SwiftPM compilation then failed before tests ran: a weak optional-self task closure inferred `Task<()?, Never>` while the stored task requires `Task<Void, Never>`. All later smoke/build/archive/IPA steps were skipped. This is a real failed run and is not to be reported as a test failure or success; the immediate fix is an explicit `guard let self else { return }` in the task closure.
- Run #227 remains the last green end-to-end workflow for the prior commit 889e275 (46 tests, 1 skipped, 0 failures; all later build/archive/IPA artifact steps succeeded).

## Progressive MP4 VideoToolbox output pipeline — 2026-12-06

- Startup instruction files: `docs/GPT_HANDOFF_PROMPT.md` and repository-root `AGENTS.md` both returned GitHub 404 on current main; neither was available to read. Continue from existing HANDOFF, PLAYBACK-CORE-PLAN, architecture, CI workflow and the user's current instructions; do not claim either missing file was read.
- Main HEAD at start of this work: 889e27551bd26e3b5f8eac2d1e5d139206fb188f.
- Latest authoritative validation before this change: Actions Run #227 (47593560548) for 889e275 completed successfully. test-and-build passed static iOS 15 checks, SDK dependency resolution, deterministic SwiftPM tests, anonymous SDK smoke test, Simulator Release build, iOS Device Archive, unsigned IPA verification and artifact upload. publish-release was skipped because the push commit message did not contain publish-release.
- The parser, StreamLoader RAM Range, AVC/HEVC sample factory, image-backed renderer bridge and their current tests are validated by Run #227. This supersedes older paragraphs below that say Run #224 or earlier results are still pending; historical failed runs remain historical failures.
- Added PlaybackVideoOutputPump: decoded outputs are PTS-ordered, only frames strictly before an exclusive safe watermark become eligible, the display scheduler selects at most one due frame per tick, and renderer backpressure retains the selected frame for retry. Older due frames may be dropped only after decode.
- Added VideoToolboxMP4PlaybackPipeline: opens the existing progressive MP4 demuxer over MP4ByteSource, reads compressed samples in table/decode order, builds timed compressed CMSampleBuffers, submits each to VideoToolbox asynchronously, tracks outstanding sample PTS and not-yet-submitted sample PTS, and computes a conservative watermark from their minimum. A decoder permit gate bounds concurrent VT submissions to min(4, configured queue capacity), while the decoded PTS reorder queue has its own configured hard capacity; together these bounds cap outstanding VT work and retained decoded image buffers. If the decoded queue fills before a safe watermark advances, the pipeline fails closed for AVPlayer fallback rather than deadlocking or dropping a frame silently. Decode-only edit/preroll frames are not displayed.
- Registered AVSampleBufferDisplayLayer with the existing AVSampleBufferRenderSynchronizer; assigning its control timebase alone was not enough to include the layer in the synchronizer renderer set.
- This is a video-only playback pipeline core. Host display-link wiring, audio MP4 sample parsing/enqueue, seek/recreate generation, lifecycle recovery, PlayerManager dual-engine activation/fallback and real-device playback remain outstanding. The app must continue to use AVPlayer until those are integrated and tested.
- This commit's Actions result must be recorded after the workflow finishes. No new IPA/Release or iOS 15.6/16.1 device acceptance is claimed here.

## VideoToolbox output to display-layer sample bridge — 2026-12-06

- Run #222 (47592796727, commit 8325c30) had 40 passing tests and one existing skip; the only failure was a wrongly encoded two-media-edit fixture. Run #223 (47593099905, commit ed91f02) passed deterministic tests including the corrected sample-table fixture and StreamLoader range integration, and passed the SDK smoke test. Its Simulator Release build was still running at last poll.
- Added MP4VideoSampleBufferFactory in commit f4fbd66: AVCC/HVCC parameter-set parsing, NAL length-prefix validation, and a compressed CMSampleBuffer factory preserving indexed DTS/PTS/duration. Run #224 (47593267364) was in deterministic tests at last poll; its own result is required.
- This change makes SampleBufferVideoRenderer turn each DecodedVideoFrame image buffer into an image-backed, ready CMSampleBuffer, retaining its PTS/duration, and exposes enqueue backpressure as a Boolean. A unit test asserts PTS, duration and ready state. It still does not implement the decode loop, output reorder/display-tick pump, audio enqueue or the active app dual-engine route.

## Edit-list fixture correction — 2026-12-06

- Run #222 (`47592796727`, commit `8325c30`) compiled the parser and ran all 41 tests. 40 passed, 1 existing test was skipped, and one new edit-list test failed because its fixture incorrectly encoded two media edits instead of the single 1.5-second rate=1 media edit the parser currently supports.
- The fixture now encodes one media segment. This preserves the explicit fail-closed policy for unsupported multi-media edit layouts rather than weakening parser validation.
- The parser's stco/co64, signed B-frame ctts, sync-frame seek backtrack, mdat range rejection, fragmented-MP4 rejection, StreamLoader random byte-range test and existing core tests passed in Run #222. The corrected fixture requires a fresh Actions pass.

## Synthetic MP4 test-builder fix — 2026-12-06

- Run #221 (`47592494391`, commit `dd91208`) compiled the parser itself but failed while compiling the new synthetic MP4 test builder. The local helper parameter was correctly renamed to `chunkOffsetOverride`, but its placeholder `makeMovieBox` call incorrectly used that label and passed nil even though `makeMovieBox` expects a concrete `chunkOffset: Int64`. It now supplies a zero placeholder; the final box is regenerated with the actual or intentionally overridden sample offset.
- Run #221 remains failed. The new commit must run the complete tests again; no parser pass is claimed until they do.

## CMTime rounding spelling correction — 2026-12-06

- Run #220 (`47592322932`, commit `b3cf1f7`) passed static checks and SDK checksum, then failed SwiftPM compilation because a broad text replacement duplicated the suffix in `roundTowardPositiveInfinityInfinity`. The previous Run #219 also showed the stale `moovOffset` declaration; that parameter was removed in `b3cf1f7`.
- This commit changes only the enum spelling to the Apple CoreMedia case `roundTowardPositiveInfinity`. Parser tests and downstream builds must run again against this exact SHA.

## MP4 parser compile follow-up — 2026-12-06

- Run #218 (`47592090277`, commit `1c4faf6`) and the following Run #219 (`47592237855`, commit `ce66c7b`) failed deterministic SwiftPM compilation. The compiler output identified (1) the Swift enum case is `roundTowardPositiveInfinity`, not `roundTowardPositive`; and (2) `parseTrack` still declared a now-removed `moovOffset` argument after the call site was simplified.
- Both compiler errors are corrected in this commit. The previous failure results remain failures; the corrected commit must independently pass its Actions run before parser status can be upgraded.
- The parser's data-range and table tests remain unverified until that run completes.

## Progressive MP4 sample-table parser hardening — 2026-12-06

- Run #216 (`47591815048`, commit `e7f4d7b`) exposed the parser's initial Data/[UInt8] mismatch at compile time. That earlier commit is superseded; byte-array conversion was corrected in `68b3d1d`.
- The current parser scans the full top-level box sequence rather than stopping at moov, detects `moof` / `mvex` fragmented files, records mdat payload ranges, and rejects every sample whose full byte range does not reside in an mdat payload. It bounds the sample index to 500,000 entries and rejects malformed table versions, overflowed PTS, unsupported sample-description indexes, and unsupported edit rates.
- Edit-list mapping accounts for leading empty edits, clips presentation samples to the media edit interval while retaining decode preroll, and chooses the preceding sync sample for a seek. Synthetic progressive-MP4 tests cover signed B-frame ctts, stts, stss, stsz, stsc, stco, co64, elst, sample byte reads, IDR backtrack, absent-stss defaults, mdat range rejection and fragmented-MP4 fallback.
- Run #217 for the previous code is still being validated; the newest hardening commit's Actions must pass before this parser is considered validated. No VT/renderer or player-engine end-to-end integration is claimed yet.

## M3 RAM byte-source integration — 2026-12-06

- CI Run #215 (`47589845602`, commit `348535a`) completed successfully: iOS 15 static compatibility checks, SDK v1.0.7 checksum, deterministic SwiftPM tests, real anonymous SDK smoke test, Simulator Release build, device Archive, unsigned IPA packaging/verification, and artifact upload all passed. The publish-release job was skipped by design because the commit did not carry the `publish-release` trigger.
- Added the `MP4ByteSource` protocol to the independent PlaybackCore package and made `StreamLoader` conform. Its async exact-range read uses the existing Range pipeline and the same in-place CENC decrypt step, returns only a bounded `Data` range, and reuses the loader's existing 64 KiB RAM prefix. Cancellation tears down the matching outstanding transfer. No media-body file writing was added.
- Added a local HTTP Range integration test that checks total byte count, an offset range beyond the prefix, prefix reuse, and that the rest of the media body is not retained by the preload cache.
- This is the byte-source layer for the RAM ISO-BMFF parser; it does not yet parse MP4 sample tables, produce VT input, activate CustomMP4Engine, or establish zero disk writes via device filesystem instrumentation.

## SwiftPM compile repair — 2026-12-06

- Run #214 (47589668734, commit 1e85bfc) passed the static iOS 15 guard and SDK v1.0.7 resolution, then failed deterministic package compilation. The compiler reported that AVSampleBufferRenderSynchronizer.timebase is a non-optional CMTimebase in the macOS SwiftPM target; RenderSynchronizerMediaClock incorrectly optional-bound it. The adapter now reads the non-optional timebase directly. No unit-test or build pass is claimed for Run #214.

## Follow-up static guard alignment — 2026-12-06

- Run #213 (47589518902, commit 940735c) passed the earlier danmaku guard after restoring the named 12% ratio, but the static script then failed because it still required the removed iOS 17-only Require hardware key.
- Updated the VideoToolbox regression guard to assert the new contract: Enable appears only inside an iOS 17 availability branch; iOS 15–16 use a nil decoder specification; VTIsHardwareDecodeSupported(codec) supplies codec capability; the runtime property remains queried only behind iOS 17 availability; and the Require key is absent. This is not a relaxed guard; it checks the deployment-safe policy requested for this branch.
- Run #213 remains failed at the static step. This follow-up commit must be validated by its own Actions run before claiming the branch green.

## iOS 15 VideoToolbox and danmaku guard repair — 2026-12-06

- CI Run #212 (47561993642, commit 746a6f3) stopped in the static iOS 15 check because the danmaku implementation had inlined its 12% vertical ratio while the regression guard still required the named ratio constant. The renderer now keeps the 0.12 ratio constant and scales placement with bounds.height * danmakuStartRatio; the layout constraint and existing static guard remain intact.
- The preceding compile failure was caused by iOS 17-only VideoToolbox decoder-specification/property keys being referenced by the iOS 15 target. Decoder creation now uses the Enable hardware key only inside if #available(iOS 17.0, *); iOS 15–16 pass nil. The hard Require key and hard requirement are removed.
- VTIsHardwareDecodeSupported(codecType) records per-codec capability on the deployment versions. On iOS 15–16, runtime hardware state remains unknown and diagnostics explicitly report 系统默认硬解（codec 支持：true/false）; this capability check is not represented as proof of a particular session's runtime hardware execution. On iOS 17+, the public session property is queried opportunistically and a failed query does not block playback.
- This commit repairs the two known CI blockers; its Actions run must still complete before the branch can be called green. No IPA or Release is claimed by this source change.

## Engine-neutral danmaku media clock — 2026-12-05

- Added `PlaybackMediaClock` with two adapters: AVPlayer fallback reads `AVPlayer.currentTime()/rate`; custom output reads the exact `CMTimebase` owned by `AVSampleBufferRenderSynchronizer`.
- PlayerManager exposes a stable AVPlayer adapter as the active clock until a custom engine is registered. Sample Buffer clock exposes the synchronizer adapter for later engine activation.
- Replaced the danmaku overlay's `AVSynchronizedLayer(playerItem:)`, KVO/current-item binding and AVPlayer periodic observer with a weak-target CADisplayLink that reads the shared media clock each display tick. Position and opacity are calculated from media time, so pause/rate/seek are driven by whichever engine supplies the clock.
- Added adapter tests for paused AVPlayer and RenderSynchronizer states. Static guard rejects AVSynchronizedLayer in PlayerScreen.
- This refactor does not activate a custom engine. Until it is registered, the overlay adapter still reads AVPlayer.

## PiP API ownership correction — 2026-12-05

- Run #209 (commit `7e7df9b312ba6f0d32ddc0fdb0455845d92eddba`) passed the iOS 15 static guard and SDK dependency validation, then failed Swift compilation: `invalidatePlaybackState()` is an `AVPictureInPictureController` method, not a `ContentSource` method. `SampleBufferPiPSession` now calls `controller.invalidatePlaybackState()`, and the static guard checks the correct owner.
- The previous Run #209 remains a failed run. New Actions must validate the corrected API.

## Static PiP guard correction — 2026-12-05

- Run #208 on commit `0e6d0936101966f09faacbd164dd3ee2308be6e4` was blocked by a static guard that searched for a synthetic single-line Swift method signature while the valid protocol implementation is formatted over multiple lines. The guard now checks the actual `skipByInterval skipInterval` parameter label. `SampleBufferPiP.swift` also imports AVFoundation explicitly for `AVSampleBufferDisplayLayer`.
- Run #208 is not a successful build/test. The async audio-flush correction is present in the subsequent main commit; the next run must verify both source compilation and PiP method signatures.

## CI compile correction — 2026-12-05

- Run #207 (commit `ee952c58063c627719719437d03edff516e3e2aa`) reached the deterministic Swift test build and failed on one concurrency annotation: `AVSampleBufferAudioRenderer.flush(fromSourceTime:)` is async. `SampleBufferPlaybackClock.flushAudio(from:)` now exposes async and awaits the framework operation. No test/build pass is claimed for Run #207.
## Sample Buffer PiP delegate adapter — 2026-12-05

- Added `SampleBufferPiPSession` / `SampleBufferPiPDelegate` using `AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:)` and all required Sample Buffer delegate callbacks: setPlaying, playable time range, paused state, render-size change and skip-by-interval completion. The session strongly retains its delegate because ContentSource keeps the playback delegate weakly.
- The adapter is not yet connected to PlayerManager/CustomMP4PlaybackEngine. The owner must provide shared-clock time range, pause state, setPlaying and seek callbacks, and invoke `invalidatePlaybackState()` after time/rate/playing updates. It is infrastructure only; actual PiP startup/background playback and device validation remain outstanding.
- Apple API contract: the system supports AVSampleBufferDisplayLayer-backed PiP and calls the delegate for setPlaying/timeRange/isPaused/skip/render-size changes. The skip completion must run only after seeking completes and the timebase reflects the new time/rate. Sources: [ContentSource](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class), [Sample Buffer delegate](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate), [skip callback requirements](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate/pictureinpicturecontroller%28_%3Askipbyinterval%3Acompletion%3A)).

## PlaybackEngine compile correction — 2026-12-06

- Current main HEAD before this correction: `c649bc0393d5e97e5c97730ebcd389d8a5973956`.
- Run #234 (`47599863371`, `d8b36ed`) and Run #235 (`47600409502`, `c649bc0`) both failed in deterministic SwiftPM compilation before tests. Run #234 reported an incompatible concrete `AVPlayerMediaClock` witness for the `PlaybackEngine.mediaClock` protocol requirement. Run #235 repeated that error and additionally reported that `MP4TrackSeekPlan` did not exist; the parser's actual public seek-plan type is `MP4SeekPlan`.
- Corrected the protocol and both engine clock properties to use the same `any PlaybackMediaClock` existential and changed the seek local to `MP4SeekPlan`. No test was deleted or weakened.
- The correction requires a fresh CI run against its own commit. Seek/rebuild is still not considered validated until that run succeeds; PlayerManager still keeps AVPlayer active and the custom engine remains unrouted.

## Main-player CustomMP4Engine integration — 2026-12-06

- `01ecb68` exposes paused start for resume seeks and accurate VideoToolbox / bounded-pipeline metrics.
- `d19efed` registers `CustomMP4Engine` in `PlayerManager`: automatic policy attempts only progressive MP4 from the current RAM-backed `StreamLoader`; Playback Lab AVPlayer-only, HLS, protected streams, unsupported MP4/video/audio formats and initialization/seek/runtime errors stay on or return to AVPlayer.
- `f06568f` adds the engine's `AVSampleBufferDisplayLayer` to the player surface and drives `displayTick()` from a CADisplayLink. AVPlayer remains the compatibility surface and is detached from the layer while custom playback is active.
- Playback controls, seek and progress use the active engine clock. PiP, AirPlay route presentation and AVPlayerItemVideoOutput swipe-frame capture switch to AVPlayer first. The existing AVPlayer-backed feature paths remain available.
- Diagnostics report the live codec, decoded/enqueued FPS windows, VideoToolbox runtime hardware state where the OS exposes it, decode queue, pending compressed samples, dropped decoded frames and AAC submission count. A/V offset and actual media-body disk writes remain UNKNOWN because this build has no independent device measurement.
- Run #236 for `a5e56c6` completed successfully; its deterministic tests, SDK smoke test, simulator Release build, device archive and IPA packaging steps are checked separately below. Run #238 stopped at the old static assertion requiring `customEngineEligible: false`; this commit replaces that obsolete assertion with checks for live engine registration, the RAM-backed source, UI layer, display callback and safe fallback. The next run must validate the integrated commit before any Release.

## A/B controls, lifecycle and compatibility follow-up — 2026-12-06

- Run #240 (`b57cdae`) reached the iOS 15 static gate and failed because the toolbar-order assertion expected the literal `AirPlayRouteButton()`; the route picker now accepts a pre-presentation fallback closure. Updated the assertion to validate the stable button symbol without reverting the safe route transition.
- The SampleBuffer player surface teardown now removes the display layer through the owning view's configuration method, avoiding access to its private layer reference.
- Playback Lab engine-policy changes now take effect for the current progressive MP4: AVPlayer-only switches the active custom engine back to AVPlayer, and Automatic re-resolves/rebuilds the current episode while preserving its position and paused/playing state.
- The AAC shared-clock engine receives the selected audio pitch algorithm. Custom startup honours paused playback when switching policies.
- App resignation triggers the existing AVPlayer compatibility fallback so background/interruption audio does not remain dependent on the custom foreground renderer.
- These are source changes awaiting Run #241 verification; no integrated engine playback or device validation is claimed yet.

## Follow-up to #241 — 2026-12-06

- Run #241 (`25083c2`) passed Xcode project generation but stopped in the static gate because the seek auto-hide assertion required the old explicit `self.` token. The async engine-neutral `Task { @MainActor in ... }` preserves the call without that token; the gate now validates the actual method call and its behavior remains in the UI source.
- Run #241 did not reach SwiftPM compilation, so the integrated code remains unverified until a new run completes.

## Active diagnostics and transition correctness — 2026-12-06

- Run #242 is validating the prior static-gate correction. This commit adds an explicit PiP fallback reason and a router regression test.
- PlayerScreen diagnostics now display PlayerManager's actual custom-engine metrics when active, including codec, decode/enqueue rates, dropped frames, queue depth, runtime hardware state and A/V offset explicitly marked UNKNOWN. Enqueue FPS is explicitly not called physical panel presentation FPS.
- Audio pitch diagnostics now report the active shared SampleBuffer audio renderer algorithm instead of the inactive AVPlayer item's setting. AVPlayer-only buffer and auto-wait values are labeled as fallback-engine values.
- App transition readiness and sleep timer now use the active engine state/control interface rather than querying or pausing a background AVPlayer while the custom engine is active.
- The SampleBuffer display layer reports ready only after its iOS 15-compatible renderer status becomes `.rendering` after frame enqueue; this is a renderer-state signal, not a physical panel-presentation measurement.

## Static gate formatting correction — 2026-12-06

- Run #242 (`6c5a000`) stopped at the static assertion requiring `CustomMP4Engine.open(source: loader)` on one line. The implementation now passes the selected AAC pitch algorithm as a second argument and formats the same call across multiple lines.
- Updated the gate to independently require the `CustomMP4Engine.open(` call and the `source: loader,` argument, preserving the RAM-backed source contract without assuming source formatting.
- Run #243 for the subsequent diagnostics/transition changes is being tracked separately; no integrated code build is claimed until the new gate and compile steps succeed.

## Router and prewarm active-engine correction — 2026-12-06

- Run #243 (`28bc25a`) stopped at a stale transition-readiness assertion that required direct AVPlayer timeControlStatus in PlayerScreen. Readiness now checks the active engine clock; the AVPlayer fallback observation remains explicitly required in PlayerManager.
- The manager's actual activation path now invokes `PlaybackEngineRouter.route` and creates CustomMP4Engine only when the router selects the custom engine. HLS, unknown container, Playback Lab AVPlayer-only, protected content and missing RAM-backed StreamLoader all retain explicit fallback reasons.
- Fixed a P1 regression discovered during integration: prewarm's wait, post-delay, per-episode and active-body checks used the inactive AVPlayer's rate. They now use `playbackIsActivelyPlaying`, so prewarm continues during SampleBuffer playback. The iOS 15 static gate checks this active-engine contract and confirms prewarm no longer reads inactive AVPlayer time/rate.
- Custom activation now reports the correct paused/playing state when a policy reload is performed while paused.
- These changes await the next full static/compile/test/build run.

## Prewarm gate completion — 2026-12-06

- Run #245 (`0dfcaa5`) failed the strengthened prewarm guard because post-delay, per-episode and active-body branches still read the compatibility AVPlayer rate. All remaining checks in `schedulePrewarm()` now use the active engine state; a duplicate active-state predicate from the initial replacement was also removed.
- The actual activation router switch now uses a non-optional local fallback reason, avoiding optional-enum pattern ambiguity.
- The static gate now inspects the activation function itself and requires `PlaybackEngineRouter.route`, the custom-engine selection branch, and the RAM-backed `source: loader` argument. It can no longer pass merely because diagnostics call the router.
- Runtime codec/queue/render/hardware diagnostics remain explicitly distinct from unmeasured physical presentation FPS, A/V offset and device disk-write observation.
- The next run is the first one expected to reach SwiftPM after the P0 registration path and strengthened static checks; compiler results will determine any further fixes.

## Diagnostic gate follows active-engine reporting — 2026-12-06

- Run #246 (`d98519e`) passed the newly added active-router checks and the iOS 15 static/UI compatibility gates, then stopped at a legacy diagnostic assertion requiring `player.avPlayer.rate` to be read directly inside PlayerScreen.
- The UI now correctly displays the active engine clock; the complete diagnostic snapshot keeps the actual compatibility AVPlayer rate separately as `avPlayerRate=` alongside `activeEngineRate=`. Updated the static check to validate that manager-owned diagnostic field instead of requiring an inactive-engine read in UI.
- No diagnostics were removed. The integrated commit still needs a successful static + compile + test + build Actions run.

## Portrait AirPlay compatibility parity — 2026-12-06

- Rechecked both player toolbar layouts after #247: landscape AirPlay already invokes AVPlayer fallback before route presentation, while portrait still used the old parameterless route picker.
- Updated portrait to use the same explicit `airPlayVideoRequiresAVPlayer` fallback. The static gate now requires both layout instances to have pre-presentation fallback closures.
- Output-pump code review confirms renderer backpressure retains the selected frame in `pendingEnqueue` and retries it on the next display tick. Late frames intentionally skipped by the scheduler remain counted separately as dropped decoded frames.

## SampleBuffer danmaku viewport geometry — 2026-12-06

- The live danmaku scheduler already reads the active `PlaybackMediaClock`, but the overlay's visible rectangle previously came only from `AVPlayerLayer.videoRect`. With AVPlayer detached during custom playback this rectangle could remain zero, hiding or misplacing danmaku.
- Exposed video presentation dimensions from the actual CoreMedia format description using `CMVideoFormatDescriptionGetPresentationDimensions` (pixel aspect ratio and clean aperture included). PlayerManager now publishes the active custom dimensions, and PlayerLayerView computes the same `resizeAspect` letterboxed rectangle while SampleBuffer is attached. AVPlayer's original `videoRect` path remains unchanged.
- The static gate checks the dimension data flow from playback core to PlayerScreen and the aspect-fit calculation.
- This compatibility fix awaits the next workflow validation.

## iOS 15 SampleBuffer readiness compatibility correction — 2026-12-06

- Run #247 passed static compatibility, all 62 SwiftPM tests and the anonymous SDK Smoke Test, but its Simulator Release Build caught two compile errors: the portrait AirPlay call had no callback closure in that SHA, and `AVSampleBufferDisplayLayer.isReadyForDisplay` is only available from iOS 17.4.
- The portrait AirPlay call is corrected in #248. This commit removes the unavailable SampleBuffer KVO and uses `AVSampleBufferDisplayLayer.status == .rendering` after the first successful display tick as the iOS 15-compatible readiness signal. The existing `AVPlayerLayer.isReadyForDisplay` KVO remains untouched for the fallback path.
- This signal reports renderer state, not physical panel presentation; diagnostic text and documentation do not label it as measured screen FPS or true display latency.

## SampleBuffer readiness gate scope correction — 2026-12-06

- The iOS 15-compatible readiness implementation uses `AVSampleBufferDisplayLayer.status == .rendering`; the AVPlayer fallback correctly retains `AVPlayerLayer.isReadyForDisplay` KVO.
- Narrowed the static assertion to prohibit only SampleBuffer's unavailable `isReadyForDisplay` usage, not the separate AVPlayerLayer observer.

## Live audio pitch A/B switch — 2026-12-06

- The SampleBuffer playback clock captures its `AVAudioTimePitchAlgorithm` at construction. Changing the Playback Lab pitch option while custom playback was active previously changed only the compatibility AVPlayerItem, not the active AAC renderer.
- The setter now rebuilds the current episode's custom engine after a pitch-mode change, preserving media position and whether playback was paused or running. Future activation and AVPlayer fallback also receive the selected mode.
- The static gate checks that the active custom-engine path reloads at the same position and restores the previous playback state.

## SampleBuffer presentation-size call-site fix — 2026-12-06

- The completed #249 Simulator Release log exposed two missed arguments after adding presentation geometry: `updateUIView` and `dismantleUIView` still called `configureSampleBufferLayer` without the new `presentationSize` parameter.
- Passed the live size in `updateUIView`, and `nil` during teardown. Strengthened the static gate to require geometry to be supplied in both view creation/update and cleared during dismantle.
- The iOS 17.4-only `AVSampleBufferDisplayLayer.isReadyForDisplay` usage found in #247/#249 has been removed; SampleBuffer readiness now uses the iOS 15-compatible `.rendering` status while AVPlayerLayer keeps its own readiness KVO.
- This commit awaits full CI confirmation.

## Active-engine high-rate telemetry correction — 2026-12-06

- During custom-engine playback, the compatibility AVPlayer is intentionally paused. Its `rate`, `timeControlStatus` and `loadedTimeRanges` must not be reported as if they described the active SampleBuffer engine.
- Speed-change result telemetry now reads the active playback clock. High-rate sampling (2× and above) has a dedicated CustomMP4Engine branch measuring media-time delta against wall time, and reports the actual synchronizer rate, decoded queue, dropped frames and selected AAC pitch algorithm.
- AVPlayer `loadedTimeRanges`-based buffer-ahead is explicitly UNKNOWN for SampleBuffer playback; decoded queue frames are reported as a separate metric.
- Static checks now require that distinction.


## v1.0.43 development — renderer clock, paused-first-frame, MP4 range cache and tail seek (2026-12-06)

- Main base: `0491827e452a14f9c2dbefd044ef0ff858b78681` (v1.0.42 / Build 42). Removed manual `AVSampleBufferDisplayLayer.controlTimebase` writes. The display layer is attached through `AVSampleBufferRenderSynchronizer.addRenderer`, whose documented contract places the renderer under synchronizer control; audio remains attached first and video joins the same synchronizer.
- Added a deterministic clock-start state used by VideoToolboxMP4PlaybackPipeline. It separately tracks first-frame enqueue, whether the shared clock has started, and user pause. Resume after a paused first enqueue starts the clock; resume before the first frame waits for it.
- Added a bounded 256 KiB block-aligned, 4 MiB LRU MP4ByteSource cache with same-block in-flight request coalescing. CustomMP4Engine.open now feeds the demuxer through it, avoiding one tiny HTTP Range task for each compressed sample while retaining exact reads and a fixed RAM ceiling.
- MP4 seek now selects the final in-range sample when the requested time falls inside that sample's presentation interval. It still rejects times beyond the final sample end. Added a table-derived `presentationEndTime` for EOS work; it is not a measured display timestamp.
- Swipe preview no longer forces CustomMP4Engine to AVPlayer. The output pump retains one latest successfully enqueued CVImageBuffer reference for a reduced-size transition preview. This is an enqueue snapshot, not proof of physical display presentation.
- Added deterministic tests for clock state, synchronizer registration, range coalescing/LRU/bounds, preview retention and near-tail seek. CI and build evidence are pending; no real-device playback or PiP result is claimed.
- Remaining before production acceptance: P0-3/P0-4/P0-5, CENC route eligibility, native SampleBuffer PiP/background driver, track rotation and lifecycle recovery. P1-2/P1-3/P1-6 may carry to v1.0.44 as requested.


## Run #256 failure and P0-2 live pipeline correction — 2026-12-06

- Run #256 (`47628881803`) for commit `626b4a53cbee9472b1cf464bd2c58360b3bb1d13` reached deterministic XCTest after iOS 15 baseline and SDK v1.0.7 checksum passed. XCTest executed 72 tests, 1 skipped, 1 failure; smoke/Simulator/Archive/IPA were skipped. The sole failure was `PlaybackSchedulingTests.testSampleBufferRenderersShareOneSynchronizer`: the test incorrectly required `displayLayer.controlTimebase` to be non-nil after `addRenderer`, although renderer clock ownership belongs to `AVSampleBufferRenderSynchronizer`. The test now checks the renderer registration and shared synchronizer relationship, not an implementation detail that the API does not promise.
- Corrected the P0-2 integration gap: `PlaybackClockStartState` is now used by VideoToolboxMP4PlaybackPipeline itself, not just tested independently. Paused first enqueue records first-frame availability; resume then starts the shared clock. Resume before the first frame waits; the first later accepted frame starts the clock. Started-clock pause/resume and rate changes remain distinct transitions.
- Run #256 remains failed and is not release evidence. This correction is queued for a new main push and fresh CI.


## v1.0.43 development — adaptive decode-ahead and native SampleBuffer PiP wiring (2026-12-06)

- Main base for this change: 5282e090c22cd7f913e139ccef71af967f56e8d3. This is an integration checkpoint, not a release candidate.
- P0-3 partial implementation: replaced shortest-sample-duration lookahead with a median of positive per-sample durations, so one extremely short VFR sample does not collapse the entire decode window. Decode-ahead is calculated as a wall-clock target of 340 ms converted to media time at the active rate (0.5x–5x). The output frame queue is sized from the exact conservative B-frame suffix minimum, a bounded four-frame VideoToolbox in-flight limit, a two-frame safety margin, nominal frame interval and estimated NV12 frame bytes. The calculated queue has a hard 64-frame cap and a 256 MiB decoded-frame budget including the in-flight allowance. If the target cannot fit, initialization fails closed to AVPlayer. This does not yet solve coordinated audio/video initial preroll; it is a partial P0-3 change and cannot be marked complete.
- Native SampleBuffer PiP is now wired for the active CustomMP4Engine path: AVPictureInPictureController.ContentSource uses the engine's actual AVSampleBufferDisplayLayer; the delegate forwards pause/resume and skip to the same engine and seek coordinator; the owner strongly retains the session and delegate; the display driver uses a serial DispatchSourceTimer while PiP is active, avoiding sole dependence on the foreground CADisplayLink. PiP is not forced to AVPlayer on button tap. AVPlayer streams still use the existing AVPlayerLayer PiP route.
- The PiP session has a separate background display-pump regression test. Real iPhone 13 Pro Max PiP (including 3x/5x and 60-second background rendering) has NOT been run. Automatic fallback for genuine SampleBuffer PiP/render failure remains enabled. Switching episodes while PiP is active still needs dedicated lifecycle acceptance and may end the active PiP session.
- PiP state is invalidated after pause, resume, seek, speed change and system active-state transitions. The skip completion callback is issued after the unified async seek returns.
- The source-derived track presentation end is exposed to the engine for PiP's time range. This is a sample-table duration boundary, not measured presentation telemetry.
- Latest observed CI before this checkpoint: Run #257 (47629178535) for 5282e090c22cd7f913e139ccef71af967f56e8d3; iOS 15 gate, SDK v1.0.7 resolution/checksum, deterministic tests, anonymous SDK smoke test and Simulator Release Build passed. Device Archive was still in progress when this note was written; no Artifact or Release was yet verified. This run does not contain the PiP/decode-ahead checkpoint above.
- Still blocking v1.0.43 production acceptance: coordinated AAC/video preroll; audio full flush + serialized automatic-flush recovery; engine EOF/drain/one-shot event and PlayerManager next-episode integration; verified CENC normalization eligibility; renderer/background/audio-session recovery; track rotation support or fail-closed routing; audio pitch timeDomain baseline decoupled from legacy experiment state. Do not publish v1.0.43 or describe 3x PiP as device-validated until these are completed and fresh CI/device evidence is recorded.
- P1-2 cold-start flow, P1-3 VideoToolbox sample index callback identity, and P1-6 decoder lifecycle async refactor remain eligible for v1.0.44 carry-forward as authorized.


## v1.0.45 ProMotion follow-up — 2026-12-06

- Clock drift correction now scales with playback rate: `max(0.30, 0.25 * max(1.0, observedRate))`. Re-anchoring uses the current parent-layer local time converted from `CACurrentMediaTime()`, not the future display-link target timestamp.
- CADisplayLink is limited to 15–30Hz for comment admission and clock checks. Each movement animation asks Core Animation for an 80–120Hz range. New comments are installed with a speed-scaled scheduling lead of `max(0.5, 0.4 * max(1.0, anchorRate))` media seconds.
- Danmaku text and NSShadow are rasterized once through UIGraphicsImageRenderer into CGImage-backed CALayers; no CATextLayer live shadow pass remains.
- DanmakuOverlay no longer observes the entire PlayerManager; its coordinator compares active clock identity, generation, revision and enabled state before materializing the comments array. PlayerLayerSurface no longer forces layout on every SwiftUI update, and its SampleBuffer layer frame is updated only when bounds change under a disabled-actions CATransaction.
- These additional UI/performance changes require fresh CI. Device-level iPhone 13 Pro Max / iOS 16.1 visual confirmation remains outstanding.


## High-rate timeline isolation and queue diagnostics — 2026-12-07

- Audited live main at base f74da9685edbc2d0ad4127281d66978a4dc5c04a against the 3x/4x device trace. loadEpisode does currently wait for AVPlayerItem.readyToPlay before calling activateCustomMP4EngineIfEligible; therefore AVPlayer preflight is a confirmed startup cost. The bypass remains a separate P1 architecture change and was not bundled into this diagnostic fix.
- CustomMP4Engine.setRate and VideoToolboxMP4PlaybackPipeline.setRate do not explicitly pause or flush the synchronizer. The logged sampleBufferPaused immediately after a rate switch needs runtime/state-transition evidence; do not attribute it to an unconditional flush.
- droppedDecodedFrames comes from PlaybackDisplayScheduler skipping older due decoded presentation frames before enqueue. It is not a count of VideoToolbox decoder failures. Diagnostics now label the source explicitly.
- High-rate sampling now uses session generation, episode ID, and active engine/item identity. A new identity starts a fresh baseline, and a backward jump is reported as a timeline reset; positions from adjacent episodes are no longer divided into misleading sub-1x values.
- Added current decoded queue capacity and observed queue high-water mark alongside current depth. Capacity is still computed from reorder depth, VideoToolbox in-flight budget, decode-ahead target and estimated frame memory (hard cap 64 / estimated decoded-frame budget 256 MiB); it must not be forced to 8 frames without a supported codec-aware design.
- Diagnostic snapshot now reports process phys_footprint through TASK_VM_INFO when the OS permits it. This is a process-level observation, not a per-queue allocation measurement; compare on the physical device during repeatable 20-episode switching.
- PlaybackSchedulingError now provides a localized explanation, and deterministic tests cover rate-sampler episode/session isolation, timeline reset and queue overflow wording.
- Validation status: CI and simulator checks are pending for this source change; physical-device playback acceptance remains unverified until the repeatable high-rate/switching test is run on the target iPhone. No version bump, tag, or Release is part of this diagnostic change.


## v1.0.50 playback lifecycle and bounded frame backpressure — 2026-12-07

- Progressive MP4 activation now calls CustomMP4Engine against the active RAM-backed StreamLoader before attaching AVPlayerItem to AVPlayer. The item and asset are retained as a fallback candidate only; AVPlayer is attached after an explicit fallback decision, so AVFoundation cannot preflight the same MP4 ranges before the custom demuxer.
- Episode switching awaits the detached custom engine's AAC renderer flush and VideoToolbox invalidation before the new engine starts. Dismissal defers active StreamLoader invalidation until the outgoing engine has stopped. AVPlayer periodic/status/failure callbacks check the captured generation, episode ID, and candidate/current item before mutating state.
- VideoToolbox decoding now reserves a decoded-output slot independently from the bounded decoder-in-flight permit. The slot is returned only after output leaves the presentation queue or after preroll/failure; this preserves HEVC reorder capacity while applying real backpressure instead of failing at ordinary queue saturation.
- A rate switch records engine-start, first-frame, AAC priming, pause/seek, requested-rate and synchronizer-rate state. If a running started timeline unexpectedly reads zero rate, the core reasserts its requested rate only while not user-paused, seeking, or stopped. This is a guarded recovery, not a claim that all device-level audio/clock stalls are solved.
- Diagnostics identify the detached AVPlayer state during custom-first startup and emit source-derived custom codec, resolution and frame interval, alongside queue depth/capacity/peak and process phys_footprint.
- Validation gate: release is contingent on deterministic tests, anonymous SDK smoke test, iOS 15 compatibility checks, simulator Release build, device Archive and packaged IPA all passing. Real iPhone playback, 3×/4× long play, rapid episode switching, audio/video sync and memory-pressure acceptance remain separately recorded and are not inferred from CI.



## v1.0.50 formal Release verified — 2026-12-07

- Formal GitHub Release: https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.50
- Release workflow: https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47724670238 — `test-and-build=success`, `publish-release=success`. A separate validation run also passed: https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47724149711.
- Release tag `v1.0.50` resolves to the exact CI-tested commit `3d0c6a17294578878549b75fcc676e4731652474`; the release is `draft=false`, `prerelease=false`. The release job re-read the remote tag/release and verified all seven required assets are non-empty.
- CI inspected the actual IPA archive: Bundle ID `com.xiaobei206.beixiaoguo`, display name `贝小果`, MinimumOSVersion `15.0`, architecture `arm64`; ZIP integrity passed. CI marks the IPA unsigned, so SideStore must re-sign it with the user's Apple Account.
- Published IPA SHA-256: `4987f4ca3fbfb7b981400a53f521a71c17814eefb48468bb42573b898434df2c`.
- Published archive SHA-256: `be218292c6e39d25673d13e3c4eabb9b2e68e6f1b365ba3ea0be37d1376c2a`.
- Published simulator ZIP SHA-256: `a20c07698e8af95e039e4900aa195e3dcb86feeae6eb1c5be713903e2e20e7d4`.
- Published `IPA-STATUS.txt` SHA-256: `dbddd27fbb7add0f6a3643c091b0ef6811ea5f9b94a8e882a885b59fca3ed6cd`; `INSTALL.md`: `a688c6c4e6fe5f9ee159fcfaa8ea43e3c46cad8f4d599a18d31ffeecd8c180cf`; `RELEASE-NOTES.md`: `eda4a8f76f4c7a3407ea8b784540cbc24ac05582a636d482f23b8ceddebb1855`.
- Published `SHA256SUMS.txt` asset SHA-256 (GitHub asset digest): `3c2000f75e70f80a43ca7efb2139bf5d98cecb1dd2dbb6a851c297ccade20d06`. The manifest lists the six package/support assets above; the manifest itself is identified by GitHub's asset digest.
- Automated checks complete; do not conflate them with real-device acceptance. Still pending on physical devices: install/re-sign on SideStore, iPhone 13 Pro Max / iOS 16.1 and iOS 15.6 playback, 3×/4× extended playback, rapid episode switching, AV sync, background recovery, PiP and repeated 20-episode memory-pressure checks. No real-device acceptance is claimed.



## iOS 15.7 danmaku regression — v1.0.51 diagnostic build, 2026-12-07

- User-provided A/B: iPhone 11 / iOS 15.7 shows danmaku correctly on v1.0.49, but not v1.0.50. User additionally forced v1.0.50 to AVPlayer-only and still saw no danmaku. Thus do not attribute the fault only to CustomMP4Engine or codec rendering.
- Tag comparison: `PlayerScreen.swift`, `PlaybackMediaClock.swift`, `AppModel.swift` and `PlaybackLab.swift` are byte-identical across v1.0.49 and v1.0.50. The fixed 80–120 Hz Core Animation hint predates v1.0.50 and is not a newly introduced change.
- v1.0.50's meaningful playback lifecycle change includes detaching the old AVPlayerItem before fetching/replacing the next one, alongside custom-core-first routing. However, forced AVPlayer-only also lacks danmaku, so this alone is not proven to be causal.
- Do not keep the speculative iOS 15 AVPlayer preflight experiment: it was removed after the AVPlayer-only counterexample.
- v1.0.51 / Build 51 is a diagnostic-only artifact. It preserves v1.0.50 playback routing and adds:
  - Request identity and generation guards for danmaku fetches; per-page server count, de-duplicated appended count, completion/failure status.
  - Overlay SwiftUI gate reason, orientation, videoRect size/origin, portrait threshold, transition/loading state, valid-to-invalid rect reporting.
  - Drawing UIView window attachment, hidden state, bounds, loaded comment count, schedule count, active layer count, DisplayLink running/stopped and shared media-clock time/rate.
  - Playback diagnostic snapshot includes danmaku enabled/count/request/load status, overlay gate/render report and clock state; render state is also added to playback telemetry and the normal diagnostic callback.
- Do not publish a formal GitHub Release. PR #2 must pass static iOS 15 checks, Swift tests, online SDK smoke test, simulator build, device Archive and unsigned IPA packaging. Distribute PR CI artifacts only.
- Physical verification still required on iPhone 11 / iOS 15.7: episode 9, danmaku enabled, 1x and 5x, then next/previous episode switching. Use the resulting report to tell data-fetch failure from SwiftUI gate suppression, detached/zero-sized renderer, empty scheduling, inactive DisplayLink or invalid/paused clock. No claim is made that v1.0.51 fixes the display yet.
