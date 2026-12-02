# 贝小果 iOS v1.0.7

## 播放器交互

- 横竖屏恢复统一的贝小果顶部操作栏。
- 倍速提供 0.5×、0.75×、1×、1.25×、1.5×、2×、3×、4×、5×。切换倍速时更新 AVPlayer 当前速率；iOS 15 监听播放状态，在 AVKit 原生播放/暂停恢复到播放状态后重新应用所选倍速。倍速标签保留小数精度（如 1.25×），不将档位四舍五入显示。
- 横屏顶部中央显示本地时间、电量图标和百分比。
- 电量显示：40% 及以上白色，20%–39% 黄色，低于 20% 红色。正常状态不使用绿色；充电闪电为白色。
- 播放中工具栏 3 秒自动隐藏，中央状态胶囊保留，点按可唤回操作栏。
- 操作栏仅位于顶部安全区域，不添加横屏全屏透明手势层。
- 保留 AVKit 原生播放/暂停、进度拖动、AirPlay、PiP 和 Now Playing。

## 构建信息

- Bundle ID：`com.xiaobei206.beixiaoguo`
- 最低系统：iOS 15.0
- Marketing Version：1.0.7
- Build：8
- SDK：openhongguo 1.0.0

## 安装与验证边界

Release IPA 由 GitHub Actions 的 iOS device Archive 打包，未使用用户个人 Apple 开发者证书签名，需要通过 SideStore 使用用户自己的 Apple Account 重新签名。

自动化构建、单元测试、Archive 与 IPA 元数据/结构检查以本次 GitHub Actions 结果为准。iOS 15.6 与 iOS 16.1 实机方向切换、AVKit 控件触摸、倍速暂停恢复、AirPlay 与 PiP 仍需目标设备实测；不能把云端 CI 描述成真机验收。
