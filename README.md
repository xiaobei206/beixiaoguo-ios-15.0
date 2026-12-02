# 贝小果 iOS 15.0

独立维护的原生 SwiftUI iPhone / iPad 客户端，最低部署版本为 **iOS 15.0**，因此覆盖 iOS 15.6 与 iOS 16.1。此仓库以已发布的 [beixiaoguo-ios-16.1](https://github.com/xiaobei206/beixiaoguo-ios-16.1) 为功能与代码迁移基线，向下兼容，不从零重写业务逻辑。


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
- 底部导航恢复为“推荐、排行榜、新剧、我的、搜索”，搜索固定最右。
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
- 底部导航调整为“推荐、排行榜、新剧、我的、搜索”，搜索位于最右侧。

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

- 五个底部入口：推荐、排行榜、新剧、我的、搜索。
- Combine 状态管理（`ObservableObject` / `@StateObject`），使用 iOS 15 可用的 `NavigationView`，不依赖 iOS 16 的 `NavigationStack`。
- 自有 [openhongguo v1.0.0](https://github.com/xiaobei206/openhongguo/releases/tag/v1.0.0) 匿名 SDK，SwiftPM 精确版本依赖，无需登录。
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

- [openhongguo v1.0.0](https://github.com/xiaobei206/openhongguo/releases/tag/v1.0.0)：自有匿名 SDK，Apache License 2.0，精确锁定版本；不跟随上游 main。
- [beixiaoguo-ios-16.1](https://github.com/xiaobei206/beixiaoguo-ios-16.1)：本次兼容迁移基线，保留已验证的产品功能、Range/CENC 实现和测试。
- [beixiaoguo-ios](https://github.com/xiaobei206/beixiaoguo-ios) 与 [kaixinguo-android](https://github.com/xiaobei206/kaixinguo-android)：分别用于参考上游 iOS 媒体实现及 Android 产品能力，不将现代版 iOS UI 架构直接移植进 iOS 15。
- CENC 与 progressive MP4 Range loader 保留 MIT 版权及许可文本；SDK 许可文本随应用资源保留。

播放器不支持 DASH manifest；需要登录的内容仍受服务端匿名权限限制。AirPlay 专用转发服务器和 Android 完整诊断面板不属于本项目当前功能。
