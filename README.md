## v1.0.81 · 接力异步回调实例身份隔离（Build 81 · iOS 15.0+）

- Wi-Fi 路径监视器投递到 MainActor 的延迟任务会校验回调所属的 `NWPathMonitor` 仍是当前实例；快速关闭再开启接力时，旧监视器事件不能污染新一轮路径状态。
- 新连接回调同样校验所属 `NWListener` 仍是当前监听器且接力处于启用状态；已退役监听器排队到达的连接会立即取消。
- `scripts/check-ios15.sh` 新增两处实例身份隔离静态回归断言；版本升至 Marketing Version 1.0.81 / Build 81，最低部署目标继续保持 iOS 15.0，SDK 仍精确锁定 openhongguo v1.1.3。
- CI 通过只代表静态门禁、测试与打包成功；快速切换接力开关、VPN/utun 路由抖动、iOS 15.7/16.1 的真实局域网互搜和手机↔Android/电视接力仍需真机验收。

## v1.0.80 · 全量审计稳定性与诊断收口（Build 80 · iOS 15.0+）

- F1：发现、排行榜、新剧和搜索的分页 footer 改为真实 ScrollView 视口可见性判断，避免非懒加载 VStack 在首屏挂载时连续翻页；播放器展示期间禁止后台分页。
- F2：SampleBuffer 渲染失败统一交由 PlayerManager 先执行 Flush/VT 重建；10 秒窗口内最多尝试两次重建，持续失败后合并回退到 AVPlayer，并保留前后台及用户暂停意图。
- F3：Seek 缩略图统一使用当前资源，兼容 CustomMP4Engine 和 AVPlayer；F5：自研 Seek 失败回退成功后不再重复执行 AVPlayer seek，失败时不误报位置更新。
- F4：Range 空闲遥测折叠连续空窗口，历史诊断回放保留 ISO-8601 原始时间；报告快照只展示当前流与缓存状态，避免重复倾倒旧 Range/弹幕 Gate 记录；设置页模式标签即时刷新，导出前清理旧临时报告。
- F6：亮度手势被系统打断时重新建立短暂提示的自动隐藏时序，避免亮度百分比永久占据控制栏。
- F7：接力连接状态日志额外记录 Network.framework 当前路径的有效远端 endpoint；F8：MP4 moov box 解析只生成一次字节数组，消除重复全量复制。
- 新增历史诊断时间戳单测与 iOS 15 静态回归门禁。CI 通过仅证明自动化检查和打包成功，不代替 iOS 15.7/16.1 真机播放、后台恢复与跨端接力验收。

## v1.0.79 · BEIXIAOGUO_DIAG_V1 结构化诊断与接力链路取证（Build 79 · iOS 15.0+）

- 新增七个独立诊断域的环形缓冲、精简/详尽模式、五个一键预设和统一文本导出；旧 diagnostics、弹幕 Gate 环和播放器时序报告继续保留。
- 接入播放器 telemetry、Bonjour 原始 TXT、发现状态、设备信息探测、发送连接状态/回执、接收广播注册/入站连接/协议回执；报告加入设备能力、en0 IPv4/IPv6、utun、VideoToolbox 硬解能力、物理内存/footprint 与热状态。
- 设置页新增诊断模式/模块开关、一键场景预设、清空全部兼容日志、复制报告和 .txt 分享。报告只在本机组装，由用户手动复制/分享；不新增账号、登录或自动上传。
- 修复播放器覆盖时推荐/排行榜/新剧的后台翻页触发。原有播放、解码、CENC、匿名设备和接力协议行为不变。
- CI 通过只证明自动化门禁/测试/打包成功；Bonjour 实机地址解析、iPhone↔Android/电视接力和 iOS 15.7/16.1 真机仍需验收。

## v1.0.78 · Bonjour/TXT 发现与 IPv4 接收端加固（Build 78 · iOS 15.0+）

- 将局域网设备发现改为 `bonjourWithTXTRecord`，修正服务类型尾点，兼容 TXT 的字符串/数据条目和大小写差异；Bonjour 刷新时保留已通过 TCP 补全的真实设备身份。
- 接收端固定 IPv4 并关闭 AWDL Peer-to-Peer；实时显示 Bonjour 注册、监听就绪、等待权限/网络和启动失败状态，诊断报告同步记录状态。
- `.inactive` 不再误停接力监听；仅关闭开关或进入后台才停止。临时网络等待不再终止扫描，投送失败后设备发现仍可继续并重试。
- 为 MP4 顶层 box 扫描增加 100,000 项上限；流加载取消后立即停止备用源尝试。静态门禁覆盖以上接力与解析边界。
- CI 通过后仍需在 iOS 15.7/16.1 实机验证本地网络授权、iPhone→Android/电视互搜、双向起播与声音交接；云端构建不代替真机验收。

## v1.0.77 · 接力取消、真实起播回执与片尾进度修复（Build 77 · iOS 15.0+)

- 修复设备信息探测回执为拒绝状态时丢弃设备身份，以及设备类型字段缺失时将电视回退成手机的问题；补齐 Apple 硬件代号到机型名的识别。
- 接收端在关闭接力、退后台、请求被替换或加载超时后取消当前处理并回传取消/超时状态；发送端只有收到身份与剧集/集数匹配的成功回执才确认交接。
- 接力发送时同步防连点，先暂停本机，再发送剧集、集数和安全夹紧后的毫秒进度；明确失败才恢复原集，结果不明则继续暂停以避免双端同时播放。
- 设备探测的异步补全增加发现代次保护与 continuation 取消收尾；续播/接力 seek 夹紧片尾位置；接入接力时收起选集、投屏和更多菜单。
- 匿名设备重置按钮增加同步防重；新增协议回退、片尾进度和 Apple 机型映射回归测试。最低部署版本仍为 iOS 15.0，SDK 仍精确锁定 openhongguo v1.1.3。
- 自动化 CI 通过后仍需在 iOS 15.7/16.1 真机验证手机↔电视接力、切后台取消、双端声音与真实起播回执。

## v1.0.76 · 跨端通用接力协议（Build 76 · iOS 15.0+）

- 在共享 Core 中新增协议 v1 的 wire contract：独立的 `device_info/device_info_ack` 探测、带 `transferId` 的 `play` / `play_ack`、设备 ID / 型号 / 平台 / 应用版本 / 类型 / 短编号，以及剧名、集数和毫秒进度。
- iOS 接收端提供独立设备信息响应；播放请求必须校验目标设备、集数、进度和大小上限。重复 transferId 现在明确返回 `accepted=false/state=duplicate`，不再冒充起播成功。
- 发送端在发出播放命令前优先探测稳定设备身份，补充发送端机型和剧名；真实起播结果由接收端回执确认后显示。旧 protocol-v1 设备仍可在有稳定 Bonjour 设备 ID 时兼容。
- iOS 15 API 兼容门禁保持不变。CI 需要通过后才视为自动化验证完成；跨 Android / TV / iOS 实机互通仍需局域网设备实测。公共 Cloudflare Worker 本身不能执行家庭局域网 mDNS/TCP 发现，需要 N1 或本地助手承载该链路。

## v1.0.75 · 自动连播时序与后台 PiP 预排收口（Build 75 · iOS 15.0+）

- 片尾确定将自动连播时，先设置过渡标记再发布 `isPlaying=false`；无下一集时仍正常展示完播提示，避免片尾到异步切集启动之间闪出控制栏。
- 自动切集期间控制栏不会被等待态强制拉起；只有新集确认进入播放态后才消费抑制标记，AVPlayer/HLS 的 KVO 与 loading 更新先后顺序均可覆盖。
- 用户/系统/PiP/音频中断导致暂停、暂停态启动和退出播放器时，及时清除一次性自动连播标记，避免把真实暂停误判为切集等待。
- 后台切入或正在启动的 PiP 时若释放方案 B 副核，保留同季 RAM loader，按当前集禁用双核并重新启动方案 A watcher；非 PiP 后台仍按原逻辑暂停。
- 保持最低 iOS 15.0 与版本/Build 门禁。CI 通过后仍须在 iOS 15.7 / 16.1 真机验收 A/B 连播、跨季连播和 PiP 退后台。

## v1.0.74 · 自动连播状态、方案 B 降级与接力回执修复（Build 74 · iOS 15.0+）

- 自动连播控制栏抑制延续到新集真正起播；切集耗时统计与一次性 UI 标记解耦，播放失败或加载结束仍处于暂停时会释放标记。
- 方案 B 在 PiP、后台或播放器回退导致双核不再安全时，保留同季可复用 RAM loader，按本集降级到方案 A 并恢复 watcher；状态文案不再误报“双核待命”。
- 80ms 副核清理期间切集使用请求代次保护，最新操作优先；关闭播放器会使等待中的旧请求失效。
- 接力接收端在返回 accepted 前检查实际播放错误和最终剧集/分集身份；接力图标替换为 iOS 15 可用的 SF Symbol。
- 保持 iOS 15.0 API 门禁；CI 通过仍需在 iOS 15.7 / 16.1 真机验收 A/B 连播、PiP 降级与双向接力回执。

## v1.0.73 · 连播/接力状态收口与 Range/CENC 健壮性修复（Build 73 · iOS 15.0+）

- 修复方案 B 副核首帧预渲染失败后的降级死路：记录当前集的降级标记、保留可复用 RAM loader、重启方案 A 监视；准备任务被取消时只清理本代索引，避免预热目标永久被跳过。
- 限制只有自动连播路径可接管已准备的跨集/跨季上下文；追踪副核交接后 80ms 的旧引擎清理，并将其串入后续切集及播放器关闭，避免竞态失效。
- 「自动连播不弹控制栏」改成一次性抑制；用户暂停/恢复、手动点亮控制栏或切清晰度后恢复正常。追踪并取消提示消失/Seek 恢复定时任务。
- 自研 MP4 管线在首帧已入队且时间线暂停时不再推进额外解码帧；片尾定时解除时不重启高频 watcher，暂停时轮询间隔降至 250ms。
- 局域网接力只在接收端实际处理完加载请求后回传成功/失败（最长 25 秒）；发送端得到成功回执后暂停本机，Bonjour 空结果不提前结束搜索，连接短暂 waiting 时等待有界超时再报错。
- HTTP 206 精确长度范围读取不再在凑满字节时立刻 cancel，以便 URLSession 自然完成和复用 Keep-Alive；对声明长度与实际响应不一致的超长数据 fail-closed。
- CENC 无 senc 时校验 saiz 样本数与 stsz 一致，并把 saiz/saio 解析异常延迟到 readAux；若有效 senc 已存在，附带异常辅助框不应遮蔽 senc。
- 修复 Playback Lab「恢复默认」未还原自动引擎策略，以及搜索 tab=剧集 遇到 PARAM_INVALID 时不回退默认 tab 的问题；增加暂停帧策略与 CENC 回归测试。
- CI 和单测通过仍不等于真机验收：需重点检查 iOS 15.7/16.1、A/B 连播 3 集、暂停高倍速、双端接力回执/音频、RAM 增长和 CDN 连接复用。

## v1.0.72 · 切集取消时保留 RAM 缓存并加速可复现发布（Build 72 · iOS 15.0+）

- 在 v1.0.71 的方案 B 无黑屏交接、控制栏抑制、副核失败降级、跨季续播和生命周期修复上，补齐「准备中的副核/样本表被取消」所有早退分支，确保已有同季 RAM loader 可安全归还缓存，而不被失效逻辑误销毁。
- 为方案 B 预热继续使用 StandbyTransitionPolicy 的安全决策，并确保取消/失败路径清除回调、释放副核、恢复预热目标状态。
- 发布 CI 不再在 Intel macOS runner 上通过 Homebrew 现场编译 XcodeGen；改为下载官方 XcodeGen 2.49.1 universal zip，并在安装前校验固定 SHA-256。不同提交使用独立 Actions 并发组，避免旧 runner 阻塞修复后的验证。
- 保持 iOS 15.0 最低部署目标与 Openhongguo SDK v1.1.3 不变；保留前版的自动连播控制栏、切季、设备重置、清晰度切换、睡眠定时器、后台释放和 Playback Lab 修复。
- 方案 A/B、声音/画面接力与 RAM 缓存增长仍必须在实体设备上做最终体验验证；CI 不能替代实机验收。

## v1.0.71 · A/B 切集无黑屏修复与 RAM 预热/生命周期加固（Build 71 · iOS 15.0+）

- 修复方案 B 提升副核时仍触发整屏加载遮罩的问题；切换到已预渲染副层时保留现有图层并原位接管，降低黑屏和布局闪烁风险。
- 修复「自动连播不弹出控制栏」被播放/分集状态监听重新拉出的问题；无缝交接期间不显示整屏「正在准备视频画面」遮罩。
- 绑定副核失败回调，副核出错后释放失效引擎并将当前分集降级到方案 A；遵循 StandbyTransitionPolicy 的播放、挂层与预渲染决策。
- 避免切集资源准备无条件取消正文 RAM 预取；在参数调整、手动切集和进后台时可安全归还同季预热 loader，降低误丢整集缓存的概率。
- 补齐跨季专辑 ID 判定、最多 300 集分页、切季封面/副标题同步和跨季失败资源释放；设备重置、切换清晰度、播完本集定时以及进入/返回后台会同步清理/恢复切集状态。
- 性能预设不再重置 A/B 模式；交接提前量滑杆改为 10ms 步进；诊断快照新增切集模式、状态和耗时；修复发现接力设备后旧超时提示不消失的问题。
- 增加 StreamLoader 区间读取取消、CENC senc/saiz 边界及副核安全策略回归测试。
- 自动化测试不能代替 iPhone 实机验收；仍需确认方案 B 声音/画面交接、RAM 字节增长、跨季续播、PiP/后台和内存压力行为。

## v1.0.70 · A/B 自动切集预热与播放稳定性加固（Build 70 · iOS 15.0+）

- 「播放实验室」新增经典、方案 A（队列预热）和方案 B（双引擎备播）三种自动切集模式；可调预热提前量、跨季自动续播、首帧预渲染和自动切集时控制栏行为，相关设置修改后立即生效。
- 方案 A 提前解析下一集并预打开 MP4 样本表，在自动切集时复用已准备的资源；预热不可用或失败时回退到普通加载路径。
- 方案 B 仅在受支持的渐进式 MP4 与安全前台场景中准备待播 Sample Buffer 引擎；交接时避免两个音频源同时播放，不满足条件时回退到常规路径。实际无缝程度仍需真机验收。
- 加固自动切集的分集/剧集代次校验，用户手动切换后作废过期预热，降低旧任务覆盖当前播放的风险；补齐跨季目标选择与过期预热缓存清理。
- 修复流加载取消时等待方可能不结束的问题；缓存身份会规整常见签名 URL 的过期参数，但不改写真正发出的媒体请求 URL。
- 加强 CENC MP4 box 数量、senc 样本数量与 saiz 辅助信息边界校验；睡眠定时器改为依据真实播放结束事件触发，并补齐定时器和任务清理。
- 加固手机接力的超时、连接数与重复请求处理，以及匿名设备重置后的播放缓存清理；最低部署目标继续保持 iOS 15.0。
- CI 通过只证明自动化检查与打包成功，不代表真实 iPhone 上的连续切集、双引擎声音/画面交接、后台/PiP 和内存压力已经验收。

## v1.0.69 · 接力设备名称改为真实机型（Build 69）

- 接力广播使用硬件标识映射具体 iPhone 型号，例如 iPhone 11、iPhone 13 Pro Max，不再统一显示“贝小果 iOS / iPhone/iPad”。
- 设备发现兼容旧版 Android 手机广播，支持将常见 Redmi K 系列代号映射为市场名称；手机名称已是机型时，详情行只显示既有编号。
- 保留 iOS 15.0 最低部署目标、设备 ID、编号生成方式、protocol v1 和原有播放行为；不增加自定义别名。

## v1.0.68 · OpenHongGuo v1.1.3 明文媒体 DRM 误判修复（Build 68）

- SwiftPM 精确锁定自有正式 SDK v1.1.3，使用该版本 Release 的 OpenhongguoCore.xcframework，并由 SwiftPM 校验 checksum。
- 修复明文 video_tab 视频因遗留字段 `gear_des_key` / `check_info` 被误识别为 DRM、继而因缺少内容密钥而无法进入播放器的问题；真正加密媒体的标记与 CENC 路径保持不变。
- CI 验证 SDK 单元测试、在线匿名 SDK smoke test、iOS Simulator 构建、iOS Device Archive 与产物 SHA-256。CI 通过不替代真实 iPhone 的播放、切集、PiP 实机验收。

## v1.0.67 · 修复 iOS 接力设备发现与接收（Build 67 · iOS 15.0+）

- 修复 Bonjour 接力服务名中错误转义的字符串插值，让 Android 能正确发现正在前台运行并开启接收的贝小果 iOS 设备。
- 修复接力发送端与接收端的诊断文案插值，避免错误信息原样显示变量占位符。
- 保留 protocol v1、仅传剧集 ID/集数/播放进度的跨设备接力约定；不传媒体 URL 或解密密钥。
- CI 覆盖 iOS 15 API 门禁、确定性测试、真实 SDK smoke test、模拟器构建、设备归档、SideStore IPA 结构和校验和验证。真实设备互通仍需在同一局域网实测。

## v1.0.65 · 手机与电视通用接力（Build 65 · iOS 15.0+）

- 设备发现同时搜索 hongguoTV 电视和已开启接收的手机，发送端统一使用 protocol v1。
- “设置与诊断”新增接收接力开关；开启时仅在 App 前台广播手机接力服务，收到任务后由本机 openhongguo 重新解析剧集和分集。
- 接力只传剧集 ID、集数与播放进度，不传媒体 URL 或解密密钥。

## v1.0.64 · 升级 openhongguo v1.1.0（Build 64 · iOS 15.0+）

- SwiftPM 精确依赖升级到自有正式 SDK v1.1.0（源码 commit `a2f0299e02a2a7a83d2a70de2ba3cff377d3c9a9`），并由 SwiftPM 校验该版本 XCFramework checksum。
- 保留 iOS 15.0 最低部署目标、现有 Sample Buffer / AVPlayer 播放路径、CENC、收藏、观看历史和播放进度。
- CI 重新执行 iOS 15 静态门禁、Swift 单测、真实匿名 SDK smoke test、模拟器 Release、Device Archive、SideStore IPA 结构和 SHA-256 校验。
- 自动化通过不替代 iPhone 11 / iOS 15.7 与 iPhone 13 Pro Max iOS 15.x 的实际播放、弹幕、PiP 和切集验收。

## v1.0.63 · 新增追更预约与画中画连续切集修复（Build 63 · iOS 15.0+）

- 新增本地「追更预约」：详情页可提前关注短剧，不依赖红果官方是否开放预约；灰色/未开放分集的后续季也可持续追踪。
- 「我的」增加追更预约管理列表，可打开作品或取消预约。预约与提醒去重状态保存在本机，不发送系统推送。
- 应用前台运行时，每 15 分钟分批扫描最多 5 部预约作品；低频检查同名后续季与新剧日历中的上线预告，发现新季出现、新季上线、已有季新增集数或明确预告时通过应用内弹窗提醒。
- 首次成功扫描只建立基线，避免将预约前已存在的季误报；同名匹配忽略常见季数后缀和标点，提醒键保存在本机以避免重启后重复弹窗。
- 修复自研 Sample Buffer PiP 切集时主动清空显示层的问题；过期异步加载在绑定共享 PiP clock/renderer 前先校验分集代次，并补齐 AVPlayer 切集后的画面就绪复核。
- 追加追更标题识别、持久化与提醒去重单元测试；最低部署目标保持 iOS 15.0。正式 Release 由主分支发布工作流基于本次重新通过的构建产物创建；PiP 连续播集及追更扫描/弹窗仍需真机验收。

## v1.0.62 · 修复画中画切集自动续播（Build 62 · iOS 15.0+）

- 修复自研 Sample Buffer 画中画在自动切换下一集时被主动停止的问题：切集期间保留系统 PiP 使用的显示层与同步时钟，让长期运行的 PiP 显示泵动态驱动新分集的播放引擎。
- 补齐后台 PiP 切集期间的首帧提交路径，并在后台解析下一集播放资源时申请短时后台任务，降低下一集尚未起播就被系统挂起的风险。
- 修复 AVPlayer 画中画切集时提前清空当前播放项的问题；PiP 活跃期间保持 AVPlayer 路径，避免更换到另一种渲染层导致小窗退出。
- 增加 AVPlayer PiP 状态同步与回归测试；最低部署目标保持 iOS 15.0。
- GitHub Actions 的编译、测试与安装包验证以本版本工作流最终结果为准；iOS 15 真机的自然播完、画中画无缝续播和前台恢复仍需实机验收。

## v1.0.61 · 倍速浮点精度显示修复（Build 61 · iOS 15.0+）

- 修复 0.9× 等非整数倍速直接显示 Float 原值的问题；播放器倍速按钮、调速面板、无障碍值与诊断页统一使用稳定的小数格式，最多两位小数并去掉无意义的尾零，正确保留 0.75×、1.25× 等档位。
- 播放速度选择与引擎应用前按百分之一档规范化；滑杆回读使用规范化后的十进制值，避免二进制浮点尾数污染 UI 状态。
- 新增单元测试覆盖 0.90000004、0.75、1.25、1.5 与 2.0；静态门禁阻止 UI 重新直接显示 Float 原值。
- 不改变 AVPlayer / Sample Buffer 播放接口、解码路径、媒体时钟、暂停/恢复与长按临时 2× 行为；最低部署目标保持 iOS 15.0。
- 真实 iPhone 连续变速、界面稳定性与长播效果仍需实机验收；CI 和正式 Release 以本次工作流远端结果为准。

## v1.0.60 · 常用倍速与 0.1× 精细调速（Build 60 · iOS 15.0+）

- 将播放器倍速入口统一为紧凑调速面板：上方显示当前速度并提供 ±0.1× 按钮，中间滑杆支持 0.5×–5.0× 范围、每档 0.1× 精细调整，下方提供 1×、1.25×、1.5×、2×、2.5×、3× 六个常用档位。
- 横屏与竖屏倍速入口、以及“更多 → 倍速”进入同一个面板；点选快捷档位或拖动滑杆时保持面板打开，便于比较和微调，点关闭或面板外区域才退出。
- 2.5× 档继续保留；低速 0.5×/0.75× 与高速 4×/5× 仍可通过 0.1× 滑杆或 ±0.1× 按钮选择。
- 精细调速沿用现有 PlayerManager、AVPlayer 与自研 Sample Buffer 引擎倍速通路，不另建播放器时钟或解码分支；不改临时长按 2× 锁定行为。
- 同步更新 iOS 15 静态门禁与版本元数据：Marketing Version 1.0.60 / Build 60，最低部署目标仍为 iOS 15.0。
- CI 和正式 Release 状态以本版本发布工作流与远端资产复核为准；真实 iPhone 上的连续调速、音画同步和长播效果仍需实机验收。

## v1.0.59 · 新增 2.5× 播放倍速（Build 59 · iOS 15.0+）

- 在现有 2× 与 3× 之间新增 **2.5×**，为 2× 偏慢、3× 偏快的剧集提供中间档。
- 横屏播放器顶部倍速菜单、竖屏倍速胶囊以及“更多 → 倍速”共用同一选项列表，选择后立即交给现有播放器速度状态机应用。
- 保留原有 0.5×、0.75×、1×、1.25×、1.5×、2×、3×、4×、5× 档位；不改变双指/长按临时 2×、暂停恢复、Seek 或解码管线。
- 同步更新 iOS 15 静态检查门禁与版本元数据：Marketing Version 1.0.59 / Build 59，最低部署目标仍为 iOS 15.0。
- CI 与 Release 结果以本版本发布工作流和 GitHub Release 远端复核为准；真实 iPhone 安装与 2.5× 连续播放效果仍需实机验收。

## v1.0.58 · VT 丢帧、Seek 与跨剧生命周期收尾修复（Build 58 · iOS 15.0+）

- 修复 VideoToolbox `.frameDropped` 回调被静默丢弃的问题：显式回传丢帧 PTS，在播放管线移除对应 pending sample、释放 decoder/output 两类许可槽位并记录诊断，避免安全水位永久停在丢帧时间点。
- 自研引擎 latest-wins Seek 改为 `completed / superseded / failed` 三态；被新请求取代的旧 Seek 不再触发 AVPlayer 回退。PlayerManager 用请求 ID 阻止旧任务恢复播放，且在 `seeking` 清除后再检查共享播放时钟。
- `VideoToolboxMP4PlaybackPipeline.stop()` 与 `fail()` 共用持有的 teardown task；`stopAndWait()` 等待同一清理任务，确保 VT decoder 生命周期排空后再切换播放实现。
- `PlayerManager.dismiss()` 保存跨剧 teardown task；下一次 `play(...)` 先等待旧引擎停止、旧 Asset 取消和 Loader 失效，避免退出第一部后立即打开第二部时两套自研解码管线重叠。
- 修正 Sample Buffer PiP 启动标记在 detach/fallback 后未清零；16ms PiP display pump 明确按 60Hz 传递 refresh rate，避免 120Hz 设备的调度窗口错配。
- 补齐播放诊断的预热配置/缓存快照、PREWARM 与 MEMORY_WARNING 遥测，复用 ISO8601 formatter；补正 SampleBuffer renderer recovery reason 插值。
- 修正新剧星期标签的中文 Locale、投屏发送期间关闭按钮、搜索翻页底部重复 spinner、About 页 SDK 版本显示；补齐 MP4 edit-list 零拷贝和字节缓存入口取消检查。
- 扩充回归测试与 `check-ios15.sh` 门禁，覆盖 VT 丢帧样本/槽位释放、Seek 三态、teardown 等待、跨剧退场等待、预热重启/淘汰顺序、预热诊断、Range 备用源重试与 prepareTask 取消。
- 版本号为 Marketing Version 1.0.58 / Build 58，最低部署目标仍为 iOS 15.0，SwiftPM 仍精确锁定 `openhongguo v1.0.8`。
- CI 通过不代表真机验收通过；SideStore 重签安装、连续切剧、连点快进、PiP、后台/音频恢复、HEVC 与弹幕同步仍需在目标 iPhone 上验证。

## v1.0.57 · iOS 15 播放稳定性与生命周期加固（Build 57 · iOS 15.0+）

- W1：当前分集预热优先于后续分集，按内存预算保留当前播放数据；前后台、音频中断恢复后按播放器状态重新启动预热；取消失效的准备任务，并在内存警告时优先释放非当前缓存。
- W2：移除应用短暂 inactive 时强制回退 AVPlayer 的路径；整理 Sample Buffer PiP 生命周期与手动启动状态；后台保存异步刷新；横竖屏策略结合前台 Scene 与控制器状态。
- W3：播放调度依据实测显示刷新间隔和倍速计算缓冲窗口，覆盖 60/120Hz；Seek 使用 latest-wins 串行处理并取消过期请求；字节窗口缓存支持等待者取消；补强 MP4 表格边界检查、缓冲 watchdog 与解码/队列遥测。
- W4：加强 CENC box、样本数、IV、辅助信息和偏移范围校验；资料库写入串行化并提供 flush；统一清晰度评分，优先使用实际画面尺寸。
- W5：电视投屏等待/超时/取消时清理连接；搜索、榜单、新片和分页请求在视图退出或请求代次变化时取消过期工作，避免旧响应覆盖新状态。
- W6：补充 iOS 15 API 静态门禁、播放调度/缓存/MP4/CENC 回归测试，并更新播放器架构说明及 CI 并发策略。
- SDK 继续精确使用 `openhongguo v1.0.8`；本次版本号为 Marketing Version 1.0.57、Build 57，最低部署目标仍为 iOS 15.0。
- 自动化 CI 通过不代表真实设备验收完成。iPhone 上的 SideStore 重签安装、播放连续性、后台/音频恢复、PiP、Seek、倍速、HEVC 与弹幕表现仍需实机确认。

## v1.0.56 · 同步 openhongguo v1.0.8 HEVC DPB 修复（Build 56 · iOS 15.0+）

- SwiftPM 精确依赖升级到自有正式版 `openhongguo v1.0.8`；CI 通过该版本 Swift Package manifest 校验 `OpenhongguoCore.xcframework.zip` 的 checksum。
- SDK 修复 HEVC level 归一化时忽略 VPS decoded-picture-buffer（DPB）需求的问题：同时考虑画面尺寸、帧率和参考帧/DPB 容量，避免将需要 8 帧参考图像的 1080p 流设置为不满足要求的 level；VPS 缺失或损坏时使用保守策略。
- 保留 v1.0.55 的自研 Sample Buffer 弹幕 Renderer 几何修复、异步身份保护和生命周期诊断；本版本不改动 App 的播放器状态机、VideoToolbox/AAC 管线、共享时钟、暂停/恢复、Seek 或倍速逻辑。
- Build Number 升至 56，最低部署目标仍为 iOS 15.0；CI 需通过 Swift 静态兼容性门禁、SwiftPM 单测、匿名 SDK smoke test、模拟器 Release、设备 Archive、IPA 元数据与 SHA-256 校验。
- CI 通过不等于 iPhone 11 / iOS 15.7 或 iPhone 13 Pro Max / iOS 16.1 的真机播放、HEVC 解码或弹幕同步验收通过。

- 正式 GitHub Release：https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.56（tag `v1.0.56`，`draft=false`、`prerelease=false`）；发布工作流：[Run #47943530266](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47943530266)，`test-and-build` 与 `publish-release` 均为 `success`。
- Tag `v1.0.56` 精确指向已测试提交 `1107e1130ebf14ee98e16765cb3a508c333a4649`；SDK SwiftPM 依赖在构建日志中确认为 `openhongguo @ 1.0.8`，并已从该版本 Release 获取 XCFramework。
- 从已上传 Actions artifact 解包核对 IPA 的 `Info.plist`：Bundle ID `com.xiaobei206.beixiaoguo`、显示名 `贝小果`、Marketing Version `1.0.56`、Build Number `56`、MinimumOSVersion `15.0`、arm64 可执行文件均符合预期。
- 七项正式资产均存在且非空：`Beixiaoguo-iOS-15.0-v1.0.56.ipa`（7,151,922 bytes）、`Beixiaoguo-iOS-15.0-v1.0.56.xcarchive.zip`（11,816,895）、`Beixiaoguo-iOS-Simulator-v1.0.56.app.zip`（13,340,599）、`INSTALL.md`（5,444）、`IPA-STATUS.txt`（259）、`RELEASE-NOTES.md`（1,130）、`SHA256SUMS.txt`（554）。
- IPA SHA-256：`968ddb971035fe102989e2440d462dce7f577a30dcab7fc941ab42e461169833`。从已下载的 CI artifact 重新计算后，SHA256SUMS 中六个条目全部匹配；manifest 自身 SHA-256 为 `14fe02dfac544c7403b66a6baf60786a0c9c23ec20f1a743298bb1ce5efd909a`，与 GitHub Release 资产摘要一致。
- IPA 是 CI 生成的未签名 SideStore 包；真实 iPhone 安装、SideStore 重签、HEVC 分集播放、弹幕可见/同步、暂停/倍速/Seek/连续切集的真机验收**仍未验证**。

## v1.0.55 · 修复自研引擎弹幕 Renderer 未挂载（Build 55 · iOS 15.0+）

- 修复自研 Sample Buffer 播放期间弹幕渲染器停留在 `not-mounted` 的几何依赖：自研引擎按当前视频区域尺寸和 Sample Buffer presentation size 计算 `effectiveVideoRect`；尺寸无效时保持无效，不再回退到可能过期的 AVPlayer rect。
- UIKit 视频矩形、presentation-state 和 ready 回调改为异步交付，并在状态写入前复核 session、presentation generation、episode 和 engine 身份，避免在 UIKit/SwiftUI 更新事务内同步修改 SwiftUI 状态，也阻止旧播放回调污染新分集。
- presentation identity 改变时重置矩形报告缓存；弹幕 renderer mount/unmount、媒体时钟绑定与诊断使用 generation 和 renderer identity 进行隔离。
- 增加 iOS 15 静态回归检查，覆盖自研引擎几何计算、异步回调身份保护、ready/rect 状态写入顺序和 renderer 生命周期事件。
- 本版不修改 `BeixiaoguoPlaybackCore`、解码器、VideoToolbox、AAC、共享播放时钟、seek、pause/resume 或播放倍速管线。
- CI 构建与正式 Release 资产状态以本版发布工作流的最终结果为准；CI 不能替代 iPhone 11 / iOS 15.7 真机确认弹幕实际显示、时钟绑定和连续切集同步。

## v1.0.54 · P0 播放器与弹幕修复重打包验证版（Build 54 · iOS 15.0+）

- 重新生成独立的 v1.0.54 / Build 54 安装包，用于与此前 v1.0.53 安装版本明确区分。
- 包含当前已发布源码中的 P0 播放状态机修复（Pause/Resume 与 Watchdog）及弹幕 Overlay Gate、渲染时钟和竖屏满高布局挂载修复。
- **本次没有新增 Swift 源码差异**：应用源码行为与 v1.0.53 相同；本次改动仅递增 Marketing Version / Build Number，并按当前 main 的发布工作流重新构建。不要将本次重打包描述为新增播放器代码修复。
- GitHub Actions 构建、publish-release 发布、自动化测试、IPA / Archive 及 Release 资产校验结果以本次工作流最终结果为准；iPhone 11 / iOS 15.7 与 iPhone 13 Pro Max / iOS 16.1 真机验收仍待实际安装验证。

## v1.0.53 · 修复竖屏满高视频不挂载弹幕（Build 53 · iOS 15.0+）

- 修复 Overlay Gate 已打开、但竖屏视频画面顶部没有完整 96pt 空间时，旧布局条件直接跳过 DanmakuOverlay 创建的问题。上方有空间时仍显示在视频画面上方；空间不足时改放在视频画面内、顶部工具栏下方的安全区域，不再因竖屏满高画面而完全没有弹幕视图。
- 视频几何诊断区分 `eligible-portrait-above-video` 与 `eligible-portrait-inside-video-top`；挂载事件记录实际 placement，便于确认时钟绑定和后续渲染事件。
- 不修改 BeixiaoguoPlaybackCore、视频解码、音频、共享媒体时钟、Pause/Resume、倍速或 Seek。
- 当前为 v1.0.53 验证候选；CI 与 iPhone 11 / iOS 15.7 真机显示验收均待完成。v1.0.52 的正式发布流程独立进行。

## v1.0.52 · iOS 弹幕门控与渲染时钟修复版（Build 52 · iOS 15.0+）

- 切集等待任务新增单调递增 token，并同时校验播放器 session、episode 与弹幕 generation；新切集、页面消失、首帧与布局完整提交时取消旧任务。等待任务超时只记录“仍保持关闭”，不再重新评估或覆盖当前 Gate 状态。
- 弹幕绘制视图强持有当前 PlaybackMediaClock；只有实际执行 update(clock:) 后才记录 DANMAKU_CLOCK_BIND，销毁或替换时记录 DANMAKU_CLOCK_UNBIND。首个文字图层实际加入时记录 DANMAKU_RENDER_EMIT。
- 诊断快照不再把播放时钟的时间冒充弹幕视图时间；未收到真实视图绑定事件时明确标为 UNKNOWN。无 state= 的布局上下文不再覆盖权威 Gate 状态。
- 本版不修改 BeixiaoguoPlaybackCore 的解码、音视频同步、播放时钟、暂停或倍速逻辑。PR #3 的 GitHub Actions #340 已通过静态检查、SwiftPM 测试、匿名 SDK smoke test、Simulator Release、iOS Device Archive 与 SideStore IPA 打包。正式 GitHub Release 由 main 分支工作流在完整构建、发布与七项资产校验全部成功后创建；CI 不代表 iPhone 11 / iOS 15.7 真机弹幕验收通过。

## v1.0.51 · P0 播放状态机修复版（Build 51 · iOS 15.0+）

- 修复自研引擎已启动时 Pause → Resume 因 `isClockStarted` 仍为 true 而跳过 synchronizer 恢复的死锁；显式 Resume 复用当前媒体时间和已入队样本，不重复 enqueue、不无故 flush。
- `setRate()` 在用户暂停期间只更新 requestedRate；只有明确 Play/Resume 才恢复时钟。Pause/Resume/Seek 控制代数防止迟到异步回调反向启动或误杀新状态。
- 拆分 Startup Watchdog 与 Playback Stall Watchdog；用户暂停、Seek、EOF、Range 数据等待不触发 stall fallback；启动通过后仍持续检测真正的媒体时钟停滞。
- 首帧提交要求有效首个 sample 已 enqueue、`AVSampleBufferDisplayLayer.status == .rendering`、无 renderer error、window 已挂载、bounds 有效、对应 CATransaction 已完成；不依赖 iOS 17.4-only API，也不把 CATransaction 当成物理 scan-out 证明。
- Danmaku Overlay Gate 校验 firstFrameCommitted、布局、loading、切集及 session/episode/generation；移除 600ms 无条件放行。旧 AVPlayerLayer readiness 只在 AVPlayerEngine 活跃时有效。
- 新增 1×/2×/3×/5×恢复策略、10 秒暂停、watchdog 分类、首帧组合提交与 Startup 信号联动和 stale Gate identity 自动化回归测试。
- GitHub Actions #335 已完成并通过：iOS 15 静态门禁、SwiftPM 单测、匿名 SDK smoke test、Simulator Release、iOS Device Archive、SideStore IPA 打包和归档校验。构建源提交：575b1d810d25586dfcf03e3d2894f08d5700dde5。
- 设备验收边界：iPhone 13 Pro Max / iOS 16.1、iPhone 11 / iOS 15.7 尚未进行真机安装/播放验证；CI 结果不冒充真机验收。

### v1.0.51 诊断基线延续

- 诊断报告包含弹幕开关、加载状态、请求 ID、弹幕条数、代数/修订号，以及每页服务端返回、去重追加、失败原因。
- 渲染侧增加 overlay 挂载/卸载、窗口附着状态、实际 bounds、排程条数、活动图层数、DisplayLink 状态和媒体时钟读数。
- 视频矩形变为无效或零尺寸时会记录 overlay 门禁原因，区分 portrait 显示区域不满足、播放器几何未就绪与渲染层未挂载。
- 诊断基线保留 v1.0.50 的引擎选择策略，不回退到未经证实的 AVPlayer 预就绪实验。

## v1.0.50 · 自研 MP4 优先启动、切集生命周期与解码背压修复（Build 50 · iOS 15.0+）

- progressive MP4 在 RAM-backed `StreamLoader` 上直接初始化 BeixiaoguoPlaybackCore；只有 HLS、AVPlayer-only、格式/解码不支持或核心初始化/运行失败才挂载 AVPlayer 回退项，避免每集先走 AVPlayer readyToPlay 再重复读取同一批 Range。
- 切集与关闭播放页时，先让旧 CustomMP4Engine 的 AAC Renderer flush、VideoToolbox 异步回调与解码器失效完成，再释放对应 StreamLoader；AVPlayer 的时间、状态、结束和失败回调均校验 session generation、episode 与 item 身份。
- 在原有最多 4 个 VideoToolbox 在途任务许可之外，新增独立的输出帧生命周期闸门：按 MP4 重排深度、解码在途额度和内存预算计算容量；许可保持到画面入队、被显示调度器跳过，或时间轴销毁，队列满时先背压解码而不是让正常高倍速压力直接变成队列溢出。
- 倍速切换时记录同步器、起播首帧、AAC priming、暂停/seek 意图与队列状态；只有原时间轴已启动、没有用户暂停/seek 且引擎仍运行时，才允许对异常零速状态重新声明目标速率。
- 保留依据媒体尺寸、帧重排深度和预算的队列容量计算，不将容量硬压到 8 帧；诊断包含进程 phys_footprint、当前/峰值队列和实际容量，丢帧字段明确表示调度器跳过的过期解码帧，而不是 VideoToolbox 解码失败。
- CI 对静态兼容门禁、SwiftPM 单元测试、匿名 SDK smoke test、模拟器 Release、设备 Archive 和 IPA 打包均通过才会发布；自动化成功不代表已经通过 iPhone 13 Pro Max / iOS 16.1 或 iOS 15.6 的 3×/4×、连续切集、音画同步及内存压力实机验收。

## v1.0.49 · 自研播放时钟恢复与解码背压修复（Build 49 · iOS 15.0+）

- 新增独立解码帧容量门闩：先申请帧容量，再申请原有最多 4 个 VideoToolbox 在途解码许可；容量许可一直持有到帧进入渲染器、被调度器丢弃或由输出队列 Flush。
- 保留原有 64 帧硬上限与 256 MiB 队列内存预算；停止或失败时取消两道门闩，唤醒等待中的解码任务，避免旧 generation 的许可被新队列复用。
- 修复已启动 SampleBuffer 时钟在暂停后无法恢复的问题：即使 \`isClockStarted\` 仍为 true，只要用户暂停过，时钟状态仍明确要求执行 resume；保留 AAC 预灌和首帧就绪保护。
- 增加队列容量、许可交接/取消、暂停切速/恢复和输出队列 Flush 回归覆盖；诊断同时记录播放意图、引擎暂停态、视频时钟暂停态和 synchronizer rate。
- CI 与自动化测试不替代 iPhone 13 Pro Max / iOS 16.1 和 iOS 15.6 真机播放验收。

## v1.0.48 · HE-AAC v1/v2 原生 AAC 格式协商（Build 48 · iOS 15.0+）

- 在既有 AAC-LC 管线基础上，解析显式 AOT 5（HE-AAC v1）和 AOT 29（HE-AAC v2）：区分核心采样率/声道与 SBR/PS 扩展后的输出采样率/声道；底层核心仍必须是 AAC-LC。
- 识别 AOT 2 后置的 \`0x2B7\` SBR 和 \`0x548\` PS 同步扩展信令；保留 PCE、未知 object type、非 AAC-LC core 与未知扩展的 fail-closed 行为。
- 对 HE-AAC 使用 CoreAudio \`AudioFormatInfo\` + \`kAudioFormatProperty_FormatList\` 协商真实 ASBD，不手工猜测 HE-AAC v1/v2 的格式标识；校验返回格式 ID、输出采样率、声道数和每包帧数。协商不可用或不匹配时仍安全回退 AVPlayer。
- CoreMedia magic cookie 继续使用完整 MP4 \`esds\` ES_Descriptor（去掉 4 字节 FullBox version/flags），不改回裸 ASC；VBR packet description、MP4 sample-table PTS/duration 和 v1.0.47 的起播/seek/watchdog 修复保持不变。
- 新增 AOT 5、AOT 29、隐式 SBR/PS 同步扩展、CoreAudio 格式和完整 ES_Descriptor cookie 的回归测试。自动化测试和 CI 不代表已经通过 iPhone 13 Pro Max / iOS 16.1 真机声音、音画同步或 3× 长播验收，仍需使用报告中的 HE-AAC 分集实测。


## v1.0.47 · AAC、首帧调度、起播兜底与 PiP 加固（Build 47 · iOS 15.0+）

- AAC magic cookie 使用完整 MP4 `esds` ES_Descriptor；VBR AAC access unit 显式附带 `AudioStreamPacketDescription`，由 `AudioConverter` 和 packet-description 单测验证。
- 起播 AAC priming 与运行期队列窗口分离，暂停态背压可释放启动门槛；历史进度 seek 对齐实际目标视频帧 PTS，并允许首个安全帧越过当前 VSync 小窗口入队。
- 修复 SampleBuffer layer ready 异步竞态，首次首帧入队可以解除黑屏遮罩；引擎 start 和续播 seek 成功后才向 UI 暴露 layer。
- 时钟为 0 或非零时，非用户暂停/非 seek 状态 3 秒未推进 50ms 均会触发 AVPlayer 安全回退，并输出起播诊断。
- CI 不代替 iPhone 13 Pro Max / iOS 16.1 和 iOS 15.6 真机验收 1×、0:00、3×/5×、声音、seek、弹幕与 PiP。

## v1.0.46 · Sample Buffer 起播死锁防护、AAC 时间戳与弹幕刷新修复（Build 46 · iOS 15.0+）

- 明确关闭 Sample Buffer synchronizer 的延迟起速启发式；共享时钟起播后监控音频 Renderer 失败状态，并在媒体时钟持续 2.5 秒没有有效推进时携带渲染器/时钟诊断安全回退 AVPlayer。显示刷新长时间中断后会重新建立 watchdog 基线，避免控制中心、短暂失活或 PiP 转场造成误回退。
- 自研引擎开始/前台恢复/系统音频中断恢复时显式激活 AVAudioSession；AAC 首次预灌目标从 340ms 增至 500ms，并在音频入队等待路径主动检查 Renderer failed 状态。
- AAC CMSampleBuffer 保留 edit-list 映射后的 PTS，将 DTS 设为 invalid；ASC 允许有限的尾部零填充，非零 HE-AAC/SBR/PS 扩展仍安全拒绝并在错误信息中附带 ASC hex。AAC magic cookie 保持使用提取的 AudioSpecificConfig，不把完整 ESDS 描述符误作 cookie。
- DanmakuOverlay 将时钟 identity、generation、revision 和显示开关暴露为 SwiftUI 值令牌；弹幕加载/开关/切集/引擎换时钟时刷新，播放 position 高频更新仍不会重复重建。窗口挂载时重新校准时间锚点，并为文字图像增加安全边距。
- 验收边界：CI 的单测、模拟器、Device Archive 和 IPA 校验不能证明真机声音、时钟、PiP 或 120Hz 弹幕已经通过；仍需在 iOS 16.1 与最低支持系统的真机安装后复测。

## v1.0.45 · HEVC 自研引擎初始化修复与 ProMotion 原生弹幕动画（Build 45 · iOS 15.0+）

- 修复 hvcC byte 21 解析：只读取低两位 lengthSizeMinusOne，不再把 constantFrameRate、numTemporalLayers、temporalIdNested 误判为保留位；使用 0x0F、0x07、0x4F 三种 temporal 字段值建立回归测试。
- HEVC 非 VPS/SPS/PPS 数组（包括 SEI 39/40）仅验证长度边界并跳过，不做参数集类型校验；AVC 配置解析不再强制 avcC 保留位为 1，兼容保留位为 0 的第三方封装器。
- malformedCodecConfiguration 诊断现在附带 avcC/hvcC 与 sample entry format、配置字节数、具体失败原因，以及前 32 字节十六进制内容。
- 弹幕改为共享 CALayer 时间容器：CAMediaTiming 的 speed/timeOffset/beginTime 对齐活动 PlaybackMediaClock，每条弹幕仅提交一次 position.x CABasicAnimation，由 Core Animation 渲染服务独立插值；CADisplayLink 只负责调度与时钟锚点维护，使用 targetTimestamp 和 60–120Hz preferredFrameRateRange。
- Info.plist 加入 CADisableMinimumFrameDurationOnPhone=true，允许支持 ProMotion 的 iPhone 使用最高 120Hz 刷新周期。保留 iOS 15.0 部署兼容与 AVPlayer 安全回退路径。


- 120Hz 弹幕进一步优化：漂移重同步阈值按当前倍速缩放，CAMediaTiming 锚点使用父层当前本地时间；弹幕位移动画请求 80–120Hz，CADisplayLink 降至 15–30Hz，仅承担入场调度和时钟检查，并按倍速提前创建动画。
- 文本与 NSShadow 通过 UIGraphicsImageRenderer 一次性栅格化为 CGImage，再由 CALayer.contents 呈现，移除 CATextLayer 的实时阴影渲染；DanmakuOverlay 改为变更签名更新，position 进度刷新不会重复 map 全量弹幕。
- PlayerLayerSurface 不再对每次 SwiftUI 更新强制 setNeedsLayout，SampleBuffer layer 的 bounds 更新仅在几何变化时以关闭隐式动画的 CATransaction 提交。

验收边界：CI 的 iOS 15 静态门禁、SwiftPM 单测、真实匿名 SDK smoke test、Simulator Release Build、iOS Device Archive 和 SideStore IPA 打包通过不等于 iPhone 13 Pro Max / iOS 16.1 真机已确认 HEVC 红果资源接管、120Hz 弹幕观感或音画同步；这些仍需安装本版本进行设备复测。

## v1.0.44 · CENC 解密 MP4 自研引擎接管与平滑弹幕时钟（Build 44 · iOS 15.0+）

- 通过实际 CENC 内存解密输出进入 MP4 sample-table demuxer；仅在解析验证成功时接管，未知保护方案、未归一化 sample entry、未知 codec 与不支持 sample table 继续安全回退 AVPlayer。
- 弹幕使用 CADisplayLink + CALayer 独立渲染，并以 host-time 平滑锚点连续推进；仅在 seek/倍速/暂停或媒体时钟漂移超过 80ms 时重新锚定，禁用位置/透明度隐式动画。

## v1.0.43 · AAC 双路预缓冲、EOS 与播放器生命周期加固（Build 43 · iOS 15.0+）

- **AAC 与共享时钟：**将音频 enqueue、全量 Flush、部分 Flush、系统自动 Flush 恢复串行化；seek/stop/rebuild 使用全量 Flush，重复停止复用同一完成任务，降低旧音频跨 generation 和重复 Flush 清掉新队列的风险。首次起播在暂停共享时钟下进行有限 AAC 预灌，按 340 ms 墙钟目标和当前 0.5×–5× 倍速换算媒体 lead；视频首帧已 enqueue、AAC 达到预灌门槛后才启动共享时钟。
- **EOS 与自动连播：**分别等待压缩视频样本提交结束、VideoToolbox 异步 callback drain、解码帧队列清空、最后一帧成功 enqueue、AAC 样本提交结束，以及共享媒体时钟到达视频 presentation end；只有播放时钟仍在前进时才发出一次 EOS。generation 和 episode ID 防止旧分集误切集；片尾冻结时间并通过统一 nextEpisode 路径处理进度与最后一集完成提示。修正 seek 落在最后一个样本持续区间内时最后一帧被过滤的问题。
- **后台与 Renderer 恢复：**非 PiP 的自研引擎在 App 进入后台时保留播放意图并暂停共享时钟，回前台按原状态恢复；iOS 音频中断遵循系统 shouldResume，移除耳机/输出设备时暂停且不自动外放。Renderer 需要 Flush 或失败时，尝试停止旧 VideoToolbox generation、Flush renderer、重建视频解码器和 AAC 游标并重新预热共享时钟；重建失败回退 AVPlayer。
- **旋转与音调：**解析 MP4 tkhd 旋转矩阵；自研视频输出仅接管 0°，90°/180°/270° 和未知变换 fail closed 到 AVPlayer。自研 AAC 的正式保音调默认明确为 .timeDomain；.spectral 与 .varispeed 仅为显式实验。
- **安全回退范围：**仅符合条件的 clear progressive MP4 可由 CustomMP4Engine 接管。受保护/CENC progressive MP4 仍走现有 StreamLoader/CENC + AVPlayer 路径；HLS、DASH、fragmented MP4、未知封装/编码、非零旋转及自研引擎初始化/解码/渲染失败均保留 AVPlayer 回退。没有移除 protected-stream 资格限制。
- **验收边界：**CI 的测试、Simulator、Device Archive 与 SideStore IPA 校验不等于真机实播。iPhone 13 Pro Max / iOS 15.6、16.1 上的连续音画同步、3×/5×长播、后台 60 秒、PiP 切集/连续 seek/回到 App、真实渲染故障恢复与听感仍需设备验收；本 Release 不宣称这些已通过。


## v1.0.42 · 自研 progressive MP4 集成与播放诊断更新（iOS 15.0+）

- 完善主 App 双引擎集成代码与播放核心：覆盖受支持的 progressive MP4 的 VideoToolbox / SampleBuffer 输出路径、AAC 与共享时钟管线、seek 重建及 renderer 生命周期处理。
- 修正 iOS 15 兼容的 SampleBuffer 就绪状态处理与视频/弹幕显示几何；加强活动引擎高倍速诊断、音频 pitch A/B 和播放状态接线。
- 保留安全兼容边界：HLS、受保护媒体、未知或不支持的封装/编码，以及自研引擎初始化、解码或渲染失败，必须保留 AVPlayer 回退路径。默认正式播放仍以 AVPlayer 为安全基线，不能把代码集成或 CI 构建描述为已经通过真机实播验收。
- CI 通过只证明当前提交完成静态门禁、自动化测试、模拟器 Release 构建、设备 Archive 和无签名 SideStore IPA 打包校验；iPhone 13 Pro Max / iOS 15.6 与 16.1 的画面、声音、连续 seek、音画同步、0.5×–5×、长按 2×、弹幕、切集、后台恢复、AirPlay、PiP、自动回退及 RAM/队列压力仍待真机验证。

## v1.0.40 · 3× 卡顿诊断与默认关闭的对照实验（iOS 15.0+）

- 诊断版默认不改变播放行为：iOS 15 仍使用既有 playImmediately 起播方式、临时 NV12 输出与高倍速暂停邻集预览策略；iOS 16+ 仍使用 v1.0.37 常驻 BGRA 输出和原邻集预览策略。
- StreamLoader 每秒汇总 Range 请求数、请求字节量、requestedOffset 近连续/前跳/回退重叠计数、有限 offset 样本，以及由内存 prefix 和 CDN 实际提供的字节与 prefix 命中比例。
- readyToPlay 时记录一次视频编码 FourCC（H.264 / HEVC）、nominalFrameRate、estimatedDataRate、分辨率、audioTimePitchAlgorithm、canPlayFastForward 与 automaticallyWaitsToMinimizeStalling。
- 诊断报告加入目标/实际倍速、timeControlStatus、等待原因、缓冲状态、当前播放点的连续缓冲余量、当前集真实缓存完整度、可用时的 accessLog 字段及最近 180 条进程内播放事件。
- 诊断绝不额外挂载 AVPlayerItemVideoOutput，不改变 Range 供数、渲染管线或默认倍速启动。Range 跳跃只是访问模式线索，不单凭它断言 AVFoundation 已进入 I-frame-only 模式。
- 播放实验室提供两个默认关闭、不持久化的 iOS 15.x 实验项：新剧集起播方式（playImmediately / 标准 rate）和音频变速算法（系统默认 / spectral / varispeed）。重启应用即恢复默认；iOS 16+ 不应用这些实验。起播实验只影响新剧集启动，音频算法切换即时作用于当前集。
- CI 通过不替代 iPhone 13 Pro Max iOS 15.6 / 16.1 真机验收；本版本用于缩小原因范围，不承诺仅凭诊断日志必定直接定位根因。

## v1.0.39 · 按系统版本隔离高倍速播放优化（iOS 15.0+）

- 修正 v1.0.38 将视频帧输出和邻集预览降载策略无条件应用到所有 iOS 版本的问题。
- iOS 15.x：保留 v1.0.38 的临时 NV12 输出，仅在开始竖向切集手势时挂载；选定倍速高于 2× 时暂停邻集首帧解码。
- iOS 16.0+：恢复 v1.0.37 的常驻 BGRA 输出，以及高倍速期间继续生成邻集首帧预览的行为，避免改变已正常的 iOS 16.1 播放链路。
- 两个系统分支均保留同一 AVPlayer、切集动画、PiP、AirPlay、弹幕、倍速档位和既有启播/恢复逻辑；不增加倍速上限。
- 静态门禁明确验证 iOS 15 / iOS 16+ 分支，CI 通过仍不替代 iPhone 13 Pro Max iOS 15.6 与 16.1 真机 3×/4×/5×对照验收。

## v1.0.38 · iOS 15.6 高倍速播放专项优化（iOS 15.0+）

- 离场帧快照输出不再常驻挂载到每个 AVPlayerItem；只有识别到竖向切集手势时才临时挂载，切集截图完成、手势取消、切换分集或退出播放器时立即移除。
- 临时快照输出使用 bi-planar YUV（NV12），不再请求 32-bit BGRA；正常播放期间不额外挂载帧输出，视频继续由单一 AVPlayerLayer 呈现。
- 选定倍速高于 2× 时，暂停/取消相邻集 AVAssetImageGenerator 首帧解码；降回 2× 或以下后自动恢复，保留已经预热的资源。
- 不改变 iOS 15 原有启播路径和系统默认音频变速算法。Apple 文档明确 iOS 15+ 默认 timeDomain 支持 1/32×–32×，spectral 计算量更高，不作为视频卡顿的修复手段。
- 播放诊断新增实际 AVPlayer.rate、累计丢帧数和等待原因，用于区分缓冲不足与视频输出处理瓶颈。CI 通过不替代 iOS 15.6 真机 3×/4×/5×验收。

## v1.0.37 · 播放器切集与 RAM 首帧预览优化（iOS 15.0+）

- 上下滑切集改为跟手联动：当前视频与相邻集预览跟随手指同步移动；未提交切集时弹性回到原位，不暂停当前集。
- 提交切集后立即启动目标集播放请求，与滑入动画并行，不再保留原先 110ms 的前置空等待；快划按预测动量映射为 100–140ms，慢拖为 160–220ms。
- 相邻首帧预览最多保留前一集、当前集、后一集三张，解码尺寸限制为 540×960；离场帧先缩小再转换为 CGImage，失败时回退缓存首帧或剧集封面/集号卡片。
- 保持单一 AVPlayer / PlayerLayerSurface，PiP、AirPlay 与弹幕播放器链路不拆分；拖动时弹幕跟随当前画面，切集提交后隐藏旧弹幕。
- 第一集下拉与最后一集上拉只做橡皮筋回弹，不触发无效切集。首帧盖板按目标集 ID 和加载状态校验，并增加播放状态及 600ms 兜底，防止 iOS 15/16 同层替换 AVPlayerItem 后 KVO 未再次触发造成盖板卡住。
- 保留 v1.0.36 的双向播放 RAM 缓存窗口、共享 Range 请求池、动态内存预算和实时播放诊断；HLS 仍仅准备播放资源，不宣称已实现 HLS 正文分片 RAM 预取。
- GitHub Actions Run #190 已通过 iOS 15 静态门禁、Core 确定性单测、真实匿名 SDK smoke test、iOS Simulator Release 构建、iOS Device Archive、SideStore IPA 封装与 Artifact 上传。iOS 15.6 / 16.1 真机连续切集、低内存和画面观感仍需设备验收。

## v1.0.36 · 三个主列表布局与分页稳定性加固（iOS 15.0+）

- 推荐、排行榜、新剧外层统一改为普通 VStack，海报区域继续使用 LazyVGrid，避免不必要的嵌套懒加载容器。
- 三个页面统一由倒数第 4 张海报作为单一预加载阈值，不再让最后多张海报同时触发分页。
- 新增共享 56 pt 固定高度分页 Footer；加载、失败重试、已加载完成和空闲状态切换时不改变 Footer 高度。
- SeriesCard 先以固定 0.72 宽高比建立封面几何尺寸，再在 overlay 中加载图片，避免图片原始尺寸影响网格布局。
- 推荐、排行榜、新剧下拉刷新均保留旧列表，只有新首屏请求成功后才替换；失败时保留原内容并提供与请求类型对应的重试。
- 排行榜和新剧分页采用整页去重与批量追加；新剧日期格式化器改为静态复用。
- 保留 v1.0.35 的 AppModel 独立请求任务、取消异常过滤和分栏错误隔离；新增三栏布局、分页、刷新和封面几何尺寸静态回归门禁。
- CI 通过不等于 iOS 15.6 / 16.1 真机验收完成；连续触底分页、下拉刷新和封面加载仍需设备验证。

## v1.0.35 · 修复首页分栏启动请求取消（iOS 15.0+）

- 推荐、排行榜、新剧和热搜的首屏请求由 AppModel 持有独立的非结构化 Task，不再依附于 SwiftUI 分栏视图的 `.task` 生命周期；切换标签或下拉刷新 UI 结束不会自动取消底层请求。
- 各分栏采用独立错误状态，避免一个列表的请求错误污染其他分栏。
- 将 `CancellationError` 与 `URLError.cancelled` 识别为取消事件，不再把它们显示成网络故障；请求任务按 UUID 核对身份后清理句柄和 loading 状态。
- 首次加载改由 `.onAppear` 启动独立任务；下拉刷新仍使用常驻 ScrollView 的 `.refreshable`。
- 增加静态回归门禁，检查请求托管、取消过滤、任务句柄清理、分栏错误隔离与刷新入口。
- 未改变 API、SDK 版本、推荐/榜单/新剧数据模型或播放器行为。CI 通过仍不替代 iOS 15.6 / 16.1 真机冷启动验收。

## v1.0.34 · 修复 iOS 15.6 推荐页分页白屏（iOS 15.0+）

- 将推荐页“加载更多”触发点从最后六张海报分别执行异步任务，收敛为列表底部的单一分页哨兵，避免同一批海报重复启动分页任务。
- 每页推荐短剧先在本地去重，再一次性追加到已显示列表，减少连续发布的 ObservableObject 状态变化。
- 分页请求失败时保留已加载海报，在底部显示明确的重试入口；成功后自动恢复正常分页状态。
- 添加 iOS 15 静态回归门禁，覆盖单一分页触发、稳定海报 ID、整页追加和失败重试。
- 本次不改变 SDK、推荐接口、海报样式、分页游标与其他栏目。CI 通过后仍需在 iOS 15.6 / 16.1 真机验证连续滚动加载。

## v1.0.33 · 红果式长按倍速与纯净播放控件（iOS 15.0+）

- 中央播放控件改为暂停态专用：播放时不显示暂停按钮；暂停且首帧就绪时显示 54 pt 圆角矢量播放三角，88 pt 点击热区，点击立即恢复播放并收起控制栏。
- 保留隐藏控制栏后的两次点击习惯：第一次轻点只唤出控制栏，第二次轻点暂停；不改变现有操作节奏。
- 长按 450 ms 后临时启用 2×；未锁定时上滑 40 pt 进入松手锁定确认，回拉至 28 pt 内取消；已锁定时下滑 40 pt 进入松手退出确认，回拉至 28 pt 内取消。
- 仅在进入确认态时触发轻震。长按期间隐藏常规工具栏、底部传输控制、PiP/投屏入口和诊断层，显示四态提示、细白进度线及 2.0× 状态；竖屏底部状态替换选集入口且保持原高度。
- PlayerManager 继续独立保存 baseSpeed；上滑锁定、下滑解锁恢复原选定倍速。补充 Core 状态测试、iOS 15 静态回归门禁与交互/交接文档。
- CI 已验证 Core 单元测试、iOS 15 兼容性检查、模拟器构建、设备 Archive 和 SideStore IPA 封装。iOS 15.6 / 16.1 真机的手势阈值、视觉比例和布局仍需实际验收。

## v1.0.32 · 更多菜单进一步收窄（iOS 15.0+）

- 将播放器“更多”菜单最大宽度从 296 pt 收窄到 248 pt，保留已有行高、字体、面板位置、高度与滚动布局。
- 系统滚动指示器仅在实际内容高度超过可见滚动区域时启用；没有溢出的页面不显示指示器。
- 新增静态回归检查，防止菜单宽度和滚动指示器条件被意外改回。
- 本次仅调整宽度及溢出提示；不改变菜单功能、选项顺序、播放行为与更新检测流程。仍需真机检查窄屏长文字与横屏溢出滚动。

## v1.0.31 · 更多菜单紧凑布局与内容自适应（iOS 15.0+）

- 修复播放器“更多”菜单按屏幕比例强行撑高、竖屏底部留出大块空白的问题。面板高度现在由当前页面实际选项数量决定，只有内容超过可用高度时才滚动。
- 收紧面板宽度、菜单行高、二级选项行高、标题区域与分隔留白；倍速、清晰度、定时关闭各页分别按内容高度布局。
- 更新检查入口文案统一为“检测更新”，与实际动作一致；不改检测流程、倍速、清晰度、定时、收藏或播放行为。
- 静态回归检查覆盖按内容计算高度、滚动溢出边界、紧凑行高与入口文案。仍需在 iPhone 竖屏/横屏真机确认视觉效果与小屏滚动体验。

## v1.0.30 · 修复 RAM 预取任务卡死与实验室状态误报（iOS 15.0+）

- 修复预热任务在播放器速率暂时为 0 时提前返回、但没有释放任务句柄，导致后续播放恢复也无法重新启动预取的问题；所有退出路径都通过任务 ID 清理自身，避免旧任务误清理新任务。
- 预热任务先等待播放器真正进入 playing，再计算配置延迟；缓冲/暂停会取消当前任务并保留 RAM 已缓存字节，恢复后按状态自动重试。
- 播放实验室的实时状态改为展示已应用配置，而不是正在编辑的草稿；显示是否有参数尚未应用、实际启动延迟、缓存预算、后续集数和单集额度。
- 明确说明延迟滑块越小越早预热，20 秒代表更久等待；当前流为 HLS 时明确显示 HLS 正文分片预取尚未实现，不再让 0 MiB 看起来像 MP4 缓存故障。
- 未改变缓存预算上限、MP4/CENC Range 分块逻辑、倍速、手势或 1.0.29 切集转场。

## v1.0.29 · 修正上下划切集入场方向（iOS 15.0+）

- 上划切下一集：旧集向上离场，新集从底部进入；下划切上一集：旧集向下离场，新集从顶部进入。
- 新集身份切换后，先在首帧等待层下无动画地布置入场位置，再等待 AVPlayerLayer 首帧可见并完成 0.18 秒推入，避免新画面沿错误方向回弹。
- 不改播放资源预热、MP4/CENC Range 正文 RAM 预缓存、HLS 资源准备、手势状态机或倍速锁定。

## v1.0.28 · 单一手势状态机与倍速锁定（iOS 15.0+）

- 删除视频画面上的并列 LongPressGesture，统一使用单个 DragGesture + 450 ms 延迟任务；普通移动超过 12 pt 立即取消待触发长按，避免吞掉上下划切集。
- 使用 @GestureState 处理系统取消手势，清理 pending hold、恢复/保留临时倍速状态、回滚中断的滑动并恢复 seek 播放状态。
- PlayerManager 独立维护 baseSpeed 与当前有效 speed，并有 off / held / locked 三种状态。正常长按松手恢复原倍速；长按下滑锁定 2x；锁定后再次长按不滑保持锁定，上滑解除并还原 baseSpeed。
- 5x 等菜单倍速与锁定 2x 分离；手动选速解除锁定并更新 baseSpeed，iOS 16+ defaultRate KVO 只接受仍有效的外部速率，不把延迟的临时 2x 通知写回 baseSpeed；退出播放器恢复 baseSpeed。
- 局域网投屏按钮使用 PiP 同款 44×44 pt 深色圆底及细白描边，内部自绘图标 22×22 pt，移除图标结构体内部的固定外框。
- 所有真实分集切换路径共用“起播后 0.5 秒隐藏控制栏”；锁定 2x 不会让完整控制栏常驻，只留下小型锁定提示。
- 新增倍速状态回归单测和静态门禁。CI 通过不代表完成 iOS 15.6 / 16.1 真机手势与图标视觉验收。

## v1.0.27 · 补齐横向预览后的自动隐藏（iOS 15.0+）

- 普通上划下一集、下划上一集；仅原地长按满 2 秒（移动不超过 10 pt）临时切到 2 倍速，松手立即恢复原倍速。没有上/下滑锁定、解锁倍速功能；普通滑动超过 12 pt 后固定为切集/亮度/进度手势。
- 2 倍速锁定/恢复方向只在长按成立后生效；锁定状态由 PlayerManager 的显式状态判定，不再用“当前是否刚好为 2×”猜测。
- 横屏右上角严格按“锁定、旋转、倍速、AirPlay、更多”单行排列；竖屏第一行以旋转替代原倍速位置，倍速移到 AirPlay 正下方，避开灵动岛/刘海区域。
- 局域网电视投屏图形改为 24 × 28 pt 可视区域（较上一版的 12 × 14 pt 放大一倍），仍保留 44 pt 点击区域。
- 竖屏视频层恢复全尺寸居中，不再为弹幕整体下移。竖屏弹幕只在实际视频画幅上方有完整 96 pt 空间时显示，并贴近视频画幅上沿；若竖屏源视频本身铺满高度、没有画幅外空间，则隐藏弹幕而不覆盖视频内容。横屏弹幕仍在视频框内部顶部区域，泳道从容器顶部约 12% 处开始。
- 修复控制栏自动隐藏：每次轻点结束都会重新启动 3 秒空闲计时；临时亮度提示会在 2 秒后清除并重新启动隐藏计时；长按倍速结束后恢复自动隐藏计时；横向滑动预览恢复播放后等待播放状态同步，再重新启动隐藏计时。
- 增加 iOS 15 静态回归门禁，覆盖隐藏控制栏时滑动继续识别、长按移动阈值、横竖屏工具栏位置、投屏图标尺寸及弹幕不进入竖屏视频框。
- 云端 CI 通过后仍需在 iOS 15.6 / 16.1 真机确认上下划切集、长按临时倍速/松手恢复、轻点/横向预览后的控制栏自动隐藏、刘海避让与弹幕分区。

## v1.0.23 · 竖屏弹幕位置修正（iOS 15.0+）

- 竖屏视频中，弹幕轨道按 AVPlayerLayer.videoRect 的实际画幅下移至画面约 68% 高度，贴近下方播放区域，同时为时间轴和控制按钮留出空间；横屏视频保持约 36% 起点。
- 位置随真实视频画幅和宽高比更新，不再使用整屏坐标或仅比原位置下移少量距离。
- 本次为针对 v1.0.22 弹幕偏高的专门修正；其他播放器功能以 v1.0.22 为基线。

## v1.0.22 · RAM 缓存、切集与拖动预览（iOS 15.0+）

- Openhongguo SDK 精确升级到 v1.0.7；SwiftPM 使用 SDK 官方 XCFramework checksum，并由依赖解析步骤校验。
- MP4 正文采用有界 RAM 分块预取，逐段校验 Range 响应；小于缓存额度的短视频可整集驻留 RAM，不主动写入闪存。
- 播放实验室提供两个独立开关：自动准备后续集资源、主动下载视频正文到 RAM。关闭正文预取仍会解析播放地址和 MP4/CENC 结构；开启后稳定播放约 3 秒准备后续两集，优先下一集，再利用剩余预算后台补充当前集正文。
- 网络缓冲时暂缓后台预取但保留已下载 RAM 数据；播放实验室显示每集真实缓存字节和文件总大小。
- 切集先暂停旧集，等待新 AVPlayerItem readyToPlay 及 AVPlayerLayer 首帧可显示，再完成滑动归位，避免上一集闪回。
- 横向快进/后退和底部进度条共用真实视频缩略图、目标时间和总时长预览；拖动期间隐藏中央播放/暂停按钮。
- 弹幕定位改为跟随 AVPlayerLayer 的真实 videoRect，按实际视频画幅布局；弹幕从视频画面约 36% 高度处开始，避开刘海和顶部工具栏，不再从整屏 y=10 位置起飘。
- 早期版本的锁定倍速手势说明仅属于历史版本；当前版本统一为长按临时 2 倍速、松手恢复。速度 / AirPlay / More 在第一行，PiP 和局域网电视投屏入口独立。
- Android 时序：控制栏空闲 3 秒隐藏，临时提示 2 秒消失，切换上下集后控制栏 0.5 秒收起；菜单面板由用户操作关闭。
- CI 通过后仍需在 iOS 15.6 / 16.1 真机验收首帧、CENC Range、低内存、长按、缩略图、PiP 和投屏。

## v1.0.21 · Android 风格自绘播放器（iOS 15.0+）

- 使用 AVPlayerLayer 只渲染视频画面，移除 AVPlayerViewController 原生播放控制栏，播放交互统一由 SwiftUI 控制层负责。
- 顶部保留返回、集数/剧名、倍速、旋转、AirPlay、自有电视投屏和三点菜单；AirPlay 与局域网电视接力是两个独立入口。
- 画中画使用真正的 AVPictureInPictureController，独立悬浮在左上角集数/剧名信息下方，不藏进三点菜单。
- 自定义播放/暂停、±10 秒、可拖动时间线、三秒自动隐藏、上下滑切集；横向手势分别处理亮度和进度预览。
- 竖屏增加支持季度、分组和滚动选集的底部抽屉；横屏隐藏选集入口，显示顶部居中的时间/电量胶囊和触摸/方向锁。
- 三点菜单加入倍速、清晰度、定时关闭、播放诊断滑动开关、弹幕开关、收藏、剧集详情与 GitHub 更新检查。
- 电池图标按 50% 及以上白色、21–49% 黄色、20% 及以下红色显示。
- 保留现有 AVPlayer、媒体取源、Range/CENC、HLS、播放进度和 SDK 逻辑；最低部署目标仍为 iOS 15.0。
- 云端 CI 已验证兼容门禁、Core 测试、真实 SDK smoke test、模拟器构建、设备 Archive 和 IPA 封装；iOS 15.6 / 16.1 真机手势、投屏与画中画仍需用户验收。

## v1.0.20 · 常驻工具栏入口与原生倍速同步

- 时间/电量胶囊从横屏工具栏移出，改为屏幕顶部中央独立常驻的 SwiftUI 按钮；竖屏位于 TrueDepth 安全区下沿，横屏仍固定在顶部中间。
- 轻点胶囊只展开贝小果 SwiftUI 工具栏；工具栏仍按原有规则自动隐藏，不在视频画面或 AVKit 视图层级添加手势。
- 修复 iOS 16+ 原生 AVKit 倍速与应用 `PlayerManager.speed` 状态脱节：同步 `AVPlayer.defaultRate`，监听系统选择，并在恢复播放时尊重系统选中的速率。
- iOS 15 保留原有应用倍速与播放恢复路径；不改视频取源、AVPlayerItem、Range/CENC、HLS、换集、弹幕、电视接力和进度记录。
- CI 将验证 iOS 15 最低部署目标、Core 测试、模拟器构建、设备 Archive 与 IPA 打包；原生菜单实际效果仍需真机验收。

## v1.0.19 · 恢复 iOS 原生播放器触控

- 撤销 v1.0.18 在播放器表面安装的 SwiftUI `simultaneousGesture(including: .all)`；它扩展到 AVKit 子视图后造成原生播放/暂停、时间轴等按钮响应异常。
- 恢复 AVPlayerViewController 原生控件独占触摸处理，不在播放器父层或 AVKit 控件层级安装点击手势。
- 贝小果工具栏保留播放开始时短暂显示及既有自动隐藏逻辑；单击画面同时唤出两套控制栏暂时不再宣称已实现。
- 不改播放器布局、AVPlayerItem、媒体取源、Range/CENC、HLS、换集、弹幕、电视接力、进度或倍速同步。
- 增加静态防回归检查，禁止在 PlayerScreen 播放器层级重新加入会覆盖 AVKit 子视图的全局同步点击手势。

## v1.0.16 · openhongguo v1.0.6 与路由协议同步

Release candidate: v1.0.15 · SDK v1.0.5 · manual anonymous identity reset.


- SDK 精确依赖升级到自有正式 Release v1.0.6，并验证 SwiftPM XCFramework checksum。
- 详情、排行、弹幕接口同步原生 V5 签名与请求元数据；播放先尝试 VideoTab，按 SDK 有界规则回退 single / multi / legacy。
- 设置与诊断页新增“更换匿名设备”；确认后只更换本机 SDK 匿名身份，不删除收藏、历史、播放进度和设置。
- 注册失败时 SDK 会尝试恢复原匿名档案；手动操作结果显示在设置页，并记录在诊断事件中。
- 保持 iOS 15.0 最低部署目标、AVPlayer、Range/CENC、倍速、弹幕和电视接力功能。
- 构建/CI 通过不代表已在 iOS 15.6 / 16.1 真机完成异常分集实播验收。

## v1.0.15 · 同步 openhongguo v1.0.5

- 本次正式发布由包含 `publish-release` 标记的主分支提交触发；构建将上传 CI 验证的 iOS Device Archive 与未签名 SideStore IPA。实机播放仍需用户设备验收。

- SwiftPM 精确依赖升级到自有正式 SDK v1.0.4，并验证该版本 XCFramework checksum。
- 新增播放接口 110001 匿名身份轮换；仅对播放接口按 SDK 上限更新本机匿名档案并重试。保留 `fallback_api` 兼容取源与 H.264 优先策略。
- 保留 iOS 15.0 最低部署目标、Range/CENC 播放、原生 AVPlayer 控件、倍速、弹幕、电视接力和进度记录。
- CI 重新执行 SDK/业务测试、真实匿名 SDK smoke test、iOS 15.0 模拟器构建、设备 Archive、未签名 SideStore IPA 结构和 SHA-256 检查。
- 构建/自动化通过不代表 iOS 15.6/16.1 真机的每个异常分集已经完成实播验收。

# 贝小果 iOS 15.0

## v1.0.12 · 同步 openhongguo v1.0.2

- SwiftPM 精确依赖从 v1.0.0 升级到自有正式 Release v1.0.2，并通过包内 XCFramework checksum 校验。
- 同步 V5 播放协议参数、分集内容类型、设备画像和签名请求头；保留 iOS 15.0 部署目标、Range/CENC 和现有播放器交互。
- CI 重新执行 SDK/业务测试、iOS 15 模拟器构建、设备归档、未签名 IPA 结构及 SHA-256 校验。
- 构建通过不代表 iPhone 15.6/16.1 实机播放已经验收。

独立维护的原生 SwiftUI iPhone / iPad 客户端，最低部署版本为 **iOS 15.0**，因此覆盖 iOS 15.6 与 iOS 16.1。此仓库以已发布的 [beixiaoguo-ios-16.1](https://github.com/xiaobei206/beixiaoguo-ios-16.1) 为功能与代码迁移基线，向下兼容，不从零重写业务逻辑。


## v1.0.11 · 关于寄语、海报栏与 App 图标修复

- 关于页主寄语改为中文“你负责开心，我负责一直偏心。”，给专属对象的句子保持中文，不做英译。
- 移除关于页中的贝小果品牌图，改为独立的心形与微光装饰；“A little iOS app, made just for you.” 降到 10pt 斜体、弱化显示，像一行不经意的小注。
- “我的收藏”和“观看历史”改成横向海报栏，默认一屏约三张，超过三项提示向左滑动，不再用“更多”按钮；卡片长按仍可取消收藏/删除记录，清空历史保留。
- 水晶苹果图片仍使用当前品牌原图；新建独立的 `BeixiaoguoCrystalIcon` AppIcon 资源名，并明确设置 `CFBundleIconName`，以刷新安装包内的系统图标标识，降低多任务卡片继续显示旧图标缓存的可能。
- SDK 与播放业务逻辑未改动；增加 UI 和图标配置防回归检查。

## v1.0.10 · UI 布局回归修复

- 底部栏目严格按 1.0.6 截图排列为“推荐、排行榜、新剧、搜索、我的”；“我的”固定最右，搜索在第四位。
- 关于页标题、信息标签和寄语正文统一使用英文；唯一保留的中文句子是底部“感谢你把好时光交给贝小果。”，不再加英文翻译。专属昵称保持不变，页面仍跟随系统深浅色。
- 详情页海报右侧最后三行固定为剧名、全 N 集、收藏；背景恢复更清晰但仍柔和的封面模糊渐变。
- 播放器顶部移除多余灰黑渐变，按键收近屏幕边缘，并用独立间距组整理右侧操作按钮。
- 扩展静态防回归检查，锁定栏目顺序、关于页文案、详情页信息顺序、封面模糊背景和播放器顶部布局。

## v1.0.9 · 详情页与关于页精修

- 多季切换按钮统一使用简短标签“第1季 / 第2季”，不再用整季标题把按钮撑宽。
- 分集按钮默认只显示集数数字；最近观看的一集保留四字标记“上次观看”。去掉每个按钮重复的“播放 / 不可播”文案和新剧圆点；不可播放的集数仍不可点击。
- 保留“继续播放”按钮和已保存的集数、时间点恢复。
- 海报右侧信息区改为底部对齐，标题缩小并靠海报下沿，避免和 iOS 导航栏居中的剧名争抢视觉焦点。
- 关于页移除强制深色模式，卡片、背景、分隔线和文字随 iOS 系统深浅色切换。
- 关于页信息标签与专属寄语改为中英双语，同时保留“TO 汜忆`模糊`”专属昵称。
- 增加自动防回归检查，固定上述季按钮、分集标签、系统外观及双语寄语要求。

## v1.0.8 · 全屏播放器、历史详情与页面修复

- 播放器由应用根视图直接使用 SwiftUI 全屏呈现，移除依赖 1×1 隐藏 UIKit 锚点的弹出链路；播放器控制器和弹幕视图显式匹配全屏容器尺寸。
- 保留 AVPlayerViewController 原生播放/暂停、进度拖动、AirPlay、系统画中画和 Now Playing；自定义工具栏继续只占顶部区域，不覆盖原生控制区域。
- 底部导航当前顺序为“推荐、排行榜、新剧、搜索、我的”，我的固定最右。
- 观看历史点击进入对应剧集详情；详情页提供明确的“继续播放”入口，按历史集数与时间点恢复，并保留逐集选择。
- 详情页移除重复剧名，整合海报、剧集信息、收藏、续播、季与分集区域。
- 关于页专属寄语使用用户指定的昵称格式“汜忆\`模糊\`”。
- 修复历史恢复错误提示与诊断日志的字符串插值。
- 自动构建不等于真实 iPhone 播放验收；iOS 15.6 / 16.1 真机的网络播放、旋转、安全区域、AirPlay 与 PiP 需要实际设备验证。


## v1.0.7 · 播放器交互恢复与倍速增强

- 横屏恢复贝小果顶部工具栏，与竖屏使用同一套产品操作入口：倍速、旋转、方向/触摸双锁、局域网电视接力和更多播放操作。
- 倍速档位为 **0.5×、0.75×、1×、1.25×、1.5×、2×、3×、4×、5×**；选择后直接设置 AVPlayer 播放速率，并监听 iOS 15 可用的播放状态变化，在 AVKit 原生暂停/继续恢复时重新应用所选倍速。
- 横屏顶部中央显示系统时间与电量；电量 ≥40% 为白色、20%–39% 为黄色、低于 20% 为红色，正常状态不再使用绿色，充电闪电也使用白色。
- 播放中顶部操作栏 3 秒自动隐藏；中央时间/电量胶囊继续显示，点击它可重新展开操作栏。
- 自定义操作只放在顶部安全区域，不覆盖视频中央和底部原生操作区，也不对横屏视频表面安装全屏透明点击手势。
- 保留 AVPlayerViewController 原生播放/暂停、时间轴拖动、AirPlay、系统画中画及 Now Playing；视频仍按完整画面比例显示，不裁切。

## v1.0.6 · 原生控件观察版

- 横屏时完全隐藏贝小果自定义工具栏，让 AVPlayerViewController 的原生播放控件独立呈现，便于在真实 iPhone 上观察系统控件的实际位置与交互区域。
- 横屏不再叠加应用级点击手势，避免透明手势层与原生播放、暂停、进度及 AirPlay / PiP 控件争抢触摸。
- 视频固定使用 `.resizeAspect`，完整显示原始画面；不再提供会裁切画面的填充模式。
- 竖屏暂时保留顶部贝小果工具栏和手动旋转入口；本版本是布局观察版，不代表最终自定义播放器界面。

## v1.0.5

- 原播放器覆盖层与全屏布局调整；保留 AVPlayer 原生播放/暂停、时间轴、AirPlay、系统画中画与 Now Playing。
- “我的”固定在底部导航最右侧；点击观看历史会直接恢复记录中的剧集、集数和播放秒数。
- 修复切换剧集时可能把旧进度写入新剧集记录的问题；海报卡片让集数优先显示，避免被评分、备注等文字截断，缺少集数信息时也不再留空。

## v1.0.4

- 播放器自适应可用屏幕区域，消除竖屏视频固定在顶部、下方大块空白的问题；保留原生 AVPlayer 控制、进度、AirPlay、系统画中画和 Now Playing。
- 将局域网 hongguoTV 接力放到独立的应用工具栏，不再额外叠加第二个 AirPlay 入口；自定义工具栏与原生视频控制区域分开布局。
- 加入手动横竖屏切换、触摸与屏幕方向双锁、横屏时间/电量提示，以及播放时控制栏自动隐藏。
- 主分栏增加淡雅的品牌氛围背景；剧集详情以本剧封面构成模糊渐变背景。
- 底部导航现按 1.0.6 截图基线恢复为“推荐、排行榜、新剧、搜索、我的”。

## v1.0.3

- 统一推荐、排行榜、新剧与搜索共用的海报比例、标题高度和副标题占位，修复网格卡片高低不齐。
- 播放页提供明确的播放/暂停入口、全屏显示模式和系统 AirPlay 设备选择；保留 0.5×–5× 倍速、画质选择及局域网电视交接。
- 弹幕改为 Core Animation 图层动画，并通过 AVSynchronizedLayer 绑定视频媒体时间，减少逐帧重绘。
- 局域网投屏改为与 Android 接近的居中选择电视卡片，保留搜索、设备信息、失败提示、重新搜索和关闭。
- 关于页面将专属寄语合并为单张卡片，顶部不再重复显示产品名称。

## v1.0.2

本版本的交付门槛是 GitHub Actions 的测试/构建与正式发布两个任务均成功；单独的编译通过不视为 Release 完成。

- App 图标与“我的”页统一使用同一张水晶苹果品牌图。
- 弹幕改为 24 FPS、四泳道、较低亮度的 UIKit/Core Graphics 绘制，并按视频媒体时间同步；弹幕分页追加时不再重建所有 SwiftUI 文本视图。
- 自有协议投屏面板精简为附近设备选择与状态反馈，不再展示冗长说明。
- 倍速菜单补齐 3×、4×、5×，并保留常用慢速档位。

## 已移植功能

- 五个底部入口：推荐、排行榜、新剧、搜索、我的。
- Combine 状态管理（`ObservableObject` / `@StateObject`），使用 iOS 15 可用的 `NavigationView`，不依赖 iOS 16 的 `NavigationStack`。
- 自有 [openhongguo v1.0.2](https://github.com/xiaobei206/openhongguo/releases/tag/v1.0.2) 匿名 SDK，SwiftPM 精确版本依赖，无需登录。
- 推荐、热搜建议、排行榜、新剧、搜索、剧集详情、多季与分集列表。
- 本地收藏、观看历史、播放进度保存与恢复。
- AVPlayer 播放 progressive MP4 / HLS；倍速、可用画质切换、上一集、下一集、自动下一集及系统播放器控制。
- progressive MP4 使用 AVAssetResourceLoader 处理 HTTP Range；CENC AES-CTR 解密支持整文件、分片、子样本和 saio 布局。
- 本地匿名设备档案、JSON 持久化、图片 URLCache、系统深浅色、诊断信息复制。
- CI 生成应用图标，构建 iOS Simulator 和 iOS device Archive，并打包、检查标准未签名 IPA。

## iOS 15 兼容策略

本项目明确以 **iOS 15.0** 为 Deployment Target，因此可运行于 iOS 15.6 和 iOS 16.1。界面避免使用 iOS 16+ 的 `NavigationStack`、`LabeledContent` 等 API；共享业务层使用 Combine 与系统播放器 API。底层 openhongguo Swift Package 的最低 iOS 版本为 13，本 App 的最低版本由 App/Core 自身设为 iOS 15.0。

## 构建与安装

参阅 [构建、IPA 与 SideStore 安装说明](docs/BUILD-AND-INSTALL.md)。GitHub Actions 在 macOS runner 上执行静态兼容性检查、SDK 依赖解析、Swift 单元测试（包括真实匿名 SDK smoke test）、模拟器构建、设备 Archive 和 IPA 结构检查。

云端构建没有你的 Apple Account、签名证书或设备配对材料，因此 Release IPA **不包含 Apple 开发者签名**。将 IPA 导入 SideStore 后，由 SideStore 使用你自己的 Apple Account 重新签名。CI 成功不代表已经在 iOS 15.6 / iOS 16.1 真机上完成安装、播放和系统画中画验证。

## 许可与参考来源

- [openhongguo v1.0.2](https://github.com/xiaobei206/openhongguo/releases/tag/v1.0.2)：自有匿名 SDK，Apache License 2.0，精确锁定版本；不跟随滚动 main。
- [beixiaoguo-ios-16.1](https://github.com/xiaobei206/beixiaoguo-ios-16.1)：本次兼容迁移基线，保留已验证的产品功能、Range/CENC 实现和测试。
- [beixiaoguo-ios](https://github.com/xiaobei206/beixiaoguo-ios) 与 [kaixinguo-android](https://github.com/xiaobei206/kaixinguo-android)：分别用于参考上游 iOS 媒体实现及 Android 产品能力，不将现代版 iOS UI 架构直接移植进 iOS 15。
- CENC 与 progressive MP4 Range loader 保留 MIT 版权及许可文本；SDK 许可文本随应用资源保留。

播放器不支持 DASH manifest；需要登录的内容仍受服务端匿名权限限制。AirPlay 专用转发服务器和 Android 完整诊断面板不属于本项目当前功能。

- 2026-12-02：SDK v1.0.2 更新后的 iOS 15.0 API/部署目标门禁已同步修正；本提交触发最终 v1.0.12 Release 验证。该版本继续保留 iOS 15.0 最低部署目标。
