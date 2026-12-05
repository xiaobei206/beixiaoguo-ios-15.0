# v1.0.35 — 分栏启动请求取消修复

- 目标版本：v1.0.35 / Build 35，最低 iOS 15.0。
- 推荐、排行榜、新剧和热搜首屏请求由 AppModel 持有独立的非结构化 Task，不随 SwiftUI 页面 `.task` 生命周期取消。
- 各分栏错误状态分离；`CancellationError` 与 `NSURLErrorCancelled` 不再显示成业务错误。
- 每个请求使用 UUID 所有权清理句柄和加载状态，防止旧请求误清理新请求。
- 页面首次加载通过 `.onAppear` 创建独立任务；下拉刷新继续由常驻 ScrollView 的 `.refreshable` 执行。
- 未改变接口协议、SDK、推荐分页行为、播放器和本地数据。
- 静态回归检查新增；GitHub Actions 需通过，iOS 15.6 与 16.1 真机冷启动、切换分栏、下拉刷新仍需实机验收。
