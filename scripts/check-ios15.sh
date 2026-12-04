#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

grep -q 'iOS: "15.0"' project.yml || { echo "project.yml must target iOS 15.0"; exit 1; }
grep -q 'IPHONEOS_DEPLOYMENT_TARGET: "15.0"' project.yml || { echo "missing explicit iOS 15.0 deployment target"; exit 1; }
grep -q '.iOS(.v15)' BeixiaoguoCore/Package.swift || { echo "Core package must support iOS 15"; exit 1; }
grep -q 'exact: "1.0.7"' BeixiaoguoCore/Package.swift || { echo "SDK must be pinned to exact 1.0.7"; exit 1; }
# xcodebuild -resolvePackageDependencies verifies the checksum declared by
# Openhongguo v1.0.7's own binaryTarget manifest.

if grep -R -n -E '@Observable|@Bindable|NavigationStack|NavigationSplitView|LabeledContent|ContentUnavailableView|presentationDetents|toolbarBackground|toolbarColorScheme|scrollContentBackground|containerRelativeFrame|safeAreaPadding|fontWeight|^[[:space:]]*Tab\(' Beixiaoguo BeixiaoguoCore/Sources --include='*.swift'; then
  echo "Found an API that is unavailable on the iOS 15 baseline."
  exit 1
fi

if grep -R -n -E 'IPHONEOS_DEPLOYMENT_TARGET[[:space:]]*=[[:space:]]*1[6-9]\.' . --include='*.yml' --include='*.yaml' --include='*.pbxproj'; then
  echo "A project target appears to require iOS 16 or newer."
  exit 1
fi

# Prevent the player presentation/layout regressions seen in v1.0.7.
grep -Fq '@ObservedObject private var player: PlayerManager' Beixiaoguo/RootView.swift || {
  echo "RootView must observe PlayerManager presentation state directly."
  exit 1
}
grep -Fq '.fullScreenCover(isPresented: playerPresentation)' Beixiaoguo/RootView.swift || {
  echo "Player must be presented from the app root."
  exit 1
}
grep -Fq '.frame(width: size.width, height: size.height, alignment: .top)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player top toolbar must be anchored to the top edge rather than vertically centered."
  exit 1
}
grep -Fq 'historyRecord: item' Beixiaoguo/Views/MineView.swift || {
  echo "Watch history must navigate to the matching series detail."
  exit 1
}
grep -Fq 'Text("继续播放")' Beixiaoguo/Views/SeriesDetailView.swift || {
  echo "Series detail must expose the history resume action."
  exit 1
}
grep -Fq 'Text("TO 汜忆`模糊`")' Beixiaoguo/Views/AboutView.swift || {
  echo "About dedication text does not match the agreed copy."
  exit 1
}
# Guard the agreed detail-page and system-appearance behavior.
grep -Fq 'Text("第\(season.index)季")' Beixiaoguo/Views/SeriesDetailView.swift || {
  echo "Season selectors must use compact 第N季 labels, not full season titles."
  exit 1
}
grep -Fq 'Text("上次观看")' Beixiaoguo/Views/SeriesDetailView.swift || {
  echo "Only the last-watched episode should retain the 上次观看 label."
  exit 1
}
if grep -Fq '不可播' Beixiaoguo/Views/SeriesDetailView.swift || grep -Fq '(episode.playable ? "播放"' Beixiaoguo/Views/SeriesDetailView.swift; then
  echo "Episode buttons must stay clean; do not add redundant playback/status labels."
  exit 1
fi
grep -Fq '@Environment(\.colorScheme) private var colorScheme' Beixiaoguo/Views/AboutView.swift || {
  echo "About page must respond to the system color scheme."
  exit 1
}
if grep -Fq '.preferredColorScheme(.dark)' Beixiaoguo/Views/AboutView.swift; then
  echo "About page must not force dark appearance."
  exit 1
fi
grep -Fq 'Text("你负责开心，我负责一直偏心。")' Beixiaoguo/Views/AboutView.swift || {
  echo "About page must include the personal Chinese dedication."
  exit 1
}
grep -Fq 'Text("A little iOS app, made just for you.")' Beixiaoguo/Views/AboutView.swift || {
  echo "About page must retain the subtle English note."
  exit 1
}
grep -Fq '.font(.system(size: 10, weight: .regular, design: .serif).italic())' Beixiaoguo/Views/AboutView.swift || {
  echo "The English note must remain small and understated."
  exit 1
}
if grep -Fq 'Image("BeixiaoguoBrand")' Beixiaoguo/Views/AboutView.swift; then
  echo "About dedication must use its own ornament, not the Beixiaoguo app icon."
  exit 1
fi
grep -Fq 'ScrollView(.horizontal, showsIndicators: false)' Beixiaoguo/Views/MineView.swift || {
  echo "Favorites and history must use horizontal poster shelves."
  exit 1
}
grep -Fq 'if count > 3' Beixiaoguo/Views/MineView.swift || {
  echo "Poster shelves must hint at left-swipe browsing when more than three items exist."
  exit 1
}
grep -Fq 'contextMenu' Beixiaoguo/Views/MineView.swift || {
  echo "Poster cards must preserve remove/unfavorite actions."
  exit 1
}
grep -Fq 'ASSETCATALOG_COMPILER_APPICON_NAME: BeixiaoguoCrystalIcon' project.yml || {
  echo "The app must use the refreshed crystal-apple icon catalog."
  exit 1
}
grep -Fq 'INFOPLIST_KEY_CFBundleIconName: BeixiaoguoCrystalIcon' project.yml || {
  echo "The bundle must explicitly name the refreshed app icon."
  exit 1
}
grep -Fq 'BeixiaoguoCrystalIcon.appiconset/BeixiaoguoCrystalIcon.png' scripts/make-app-icon.swift || {
  echo "The crystal-apple icon generator must write the new icon catalog."
  exit 1
}
grep -Fq 'filename" : "BeixiaoguoCrystalIcon.png"' Assets.xcassets/BeixiaoguoCrystalIcon.appiconset/Contents.json || {
  echo "The refreshed app icon set must reference the generated PNG."
  exit 1
}
grep -Fq '.navigationTitle("About")' Beixiaoguo/Views/AboutView.swift || {
  echo "About page title must be English."
  exit 1
}
grep -Fq 'infoRow("App Name", "Beixiaoguo")' Beixiaoguo/Views/AboutView.swift || {
  echo "About page information labels must be English-only."
  exit 1
}
grep -Fq 'Text("感谢你把好时光交给贝小果。")' Beixiaoguo/Views/AboutView.swift || {
  echo "About page must preserve the Chinese closing sentence without translation."
  exit 1
}
if grep -Fq 'Thanks for sharing your good moments with Beixiaoguo.' Beixiaoguo/Views/AboutView.swift; then
  echo "Do not translate the single Chinese closing sentence."
  exit 1
fi
if grep -Fq '应用名称 · App Name' Beixiaoguo/Views/AboutView.swift || grep -Fq '关于贝小果 · About' Beixiaoguo/Views/AboutView.swift; then
  echo "About page must not use bilingual headings or labels."
  exit 1
fi
search_line=$(grep -nF '.tabItem { Label("搜索"' Beixiaoguo/RootView.swift | cut -d: -f1)
mine_line=$(grep -nF '.tabItem { Label("我的"' Beixiaoguo/RootView.swift | cut -d: -f1)
[ "$search_line" -lt "$mine_line" ] || {
  echo "Bottom navigation must put Search fourth and My at the far right."
  exit 1
}
grep -Fq '.blur(radius: 38)' Beixiaoguo/Views/Components.swift || {
  echo "Series detail must render the cover-based blurred background."
  exit 1
}
if grep -Fq 'colors: [Color.black.opacity(0.72), Color.black.opacity(0.30), .clear]' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "Player header must not add the obsolete dark gradient."
  exit 1
fi
# Preserve the v1.0.9 player capabilities while adjusting only its layout.
grep -Fq 'private let playbackRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 5.0]' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Custom player speed controls must keep the 3x/4x/5x options."
  exit 1
}
grep -Fq 'toggleDualLock(isLandscape: isLandscape)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain touch/orientation dual lock."
  exit 1
}
grep -Fq 'TVHandoffGlyph()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain local TV handoff."
  exit 1
}
grep -Fq '.frame(width: 24, height: 28)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The local TV glyph must be twice the previous visual size while preserving its 44pt hit target."
  exit 1
}
grep -Fq 'playbackRateButton()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Speed selection must remain accessible in both orientations."
  exit 1
}
grep -Fq '.padding(.trailing, 37)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait speed selector must align directly below AirPlay."
  exit 1
}
grep -Fq 'orientationLockButton()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Landscape single-row toolbar must retain the touch/orientation lock."
  exit 1
}
python3 - <<'PY'
from pathlib import Path
s = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
start = s.index("if isLandscape {", s.index("private func topBar("))
end = s.index("} else {", start)
row = s[start:end]
names = ["orientationLockButton()", "rotateButton(isLandscape: true)", "playbackRateButton()", "AirPlayRouteButton()", "moreOptionsButton()"]
positions = [row.index(name) for name in names]
assert positions == sorted(positions), "Landscape toolbar order must be lock, rotate, speed, AirPlay, More"
PY
grep -Fq 'AVPlayerLayer' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The custom player must render through AVPlayerLayer."
  exit 1
}
if grep -Fq 'AVPlayerViewController' Beixiaoguo/Views/PlayerScreen.swift ||
   grep -Fq 'showsPlaybackControls' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "Player must not mount a second native AVKit control layer."
  exit 1
fi
grep -Fq 'AVPictureInPictureController(playerLayer: layer)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The custom PiP button must attach to the actual AVPlayerLayer."
  exit 1
}
grep -Fq 'startPictureInPicture()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The custom PiP button must start real system picture-in-picture."
  exit 1
}
grep -Fq 'AVRoutePickerView' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The AirPlay button must use Apple's route picker."
  exit 1
}
grep -Fq 'accessibilityLabel("画中画")' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The dedicated PiP entry must remain discoverable."
  exit 1
}
python3 - <<'PY'
from pathlib import Path
detail = Path("Beixiaoguo/Views/SeriesDetailView.swift").read_text()
hero = detail[detail.index("private func hero("):detail.index("private func playEpisode(")]
title = hero.index("Text(series.title)")
count = hero.index(r'Text("全\(series.episodeCount)集")')
favorite = hero.index("model.toggleFavorite")
assert title < count < favorite, "Detail hero order must be title, full episode count, favorite."
PY
# The custom AVPlayerLayer player may use simultaneous long-press recognition for
# the Android-style temporary 2x gesture, but must not install tap recognizers.
if grep -Fq 'UITapGestureRecognizer' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "PlayerScreen must not install competing tap recognizers."
  exit 1
fi
# The clock/battery capsule is landscape-only and never doubles as a persistent reveal button.
grep -Fq 'ClockBatteryPill()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Landscape must retain the centered clock/battery capsule."
  exit 1
}
if grep -Fq 'Button(action: onTap)' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "The time/battery capsule must not be a permanent reveal control."
  exit 1
fi
grep -Fq 'percent <= 20' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Battery icon must be red at 20 percent and below."
  exit 1
}
grep -Fq 'percent < 50' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Battery icon must be yellow from 21 through 49 percent."
  exit 1
}
grep -Fq 'x: horizontalInset + 38 + 22' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The floating PiP button must be anchored under the upper-left episode metadata."
  exit 1
}
grep -Fq 'private func episodeDrawerOverlay' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait must keep the custom episode drawer."
  exit 1
}
grep -Fq 'LongPressGesture(minimumDuration: 2.0, maximumDistance: 10)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Double-speed hold must require two seconds of stationary long press."
  exit 1
}
grep -Fq 'if gestureMode == .revealOnly && distance > 12' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Swipes must remain active when the control bar was hidden at touch-down."
  exit 1
}
grep -Fq 'LongPressGesture(minimumDuration: 2.0, maximumDistance: 10)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Temporary 2x must require a deliberate stationary two-second hold."
  exit 1
}
grep -Fq 'player.beginHold()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Long press must enter the PlayerManager temporary-speed state."
  exit 1
}
grep -Fq 'player.endHold()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Releasing temporary 2x must restore the selected playback rate."
  exit 1
}
grep -Fq 'scheduleAutoHide()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Completed player interactions must restart the control auto-hide timer."
  exit 1
}
grep -Fq 'flashMessage("亮度' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Brightness feedback must be transient instead of blocking auto-hide."
  exit 1
}
grep -Fq 'self.scheduleAutoHideAfterSeekResume()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "A resumed horizontal seek must restart auto-hide after playback state settles."
  exit 1
}
if grep -R -n -E 'case locked|doubleSpeedState == \.locked|endHold\(swiped:|holdWasLocked|holdSwiped|上滑松开取消锁定|下滑松开锁定' Beixiaoguo BeixiaoguoCore/Sources --include='*.swift'; then
  echo "Swipe-to-lock/unlock 2x behavior must be fully removed."
  exit 1
fi
grep -Fq 'generateCGImagesAsynchronously' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Seek gestures and timeline dragging must provide actual video-frame thumbnails."
  exit 1
}
grep -Fq 'observeReadyForDisplay()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Episode transitions must observe AVPlayerLayer first-frame readiness."
  exit 1
}
grep -Fq 'mediaPrefetchEnabled' BeixiaoguoCore/Sources/BeixiaoguoCore/PlaybackLab.swift || {
  echo "Resource prewarm and media-body RAM prefetch must have independent configuration."
  exit 1
}
grep -Fq 'Toggle("同时预下载视频正文到 RAM"' Beixiaoguo/Views/PlaybackLabView.swift || {
  echo "Playback Lab must expose the independent media-body prefetch switch."
  exit 1
}
grep -Fq 'onVideoRectChange: { rect in' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must follow the actual AVPlayerLayer video rect."
  exit 1
}
grep -Fq '.position(x: playerVideoRect.midX, y: playerVideoRect.midY)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must be aligned to the actual video image bounds."
  exit 1
}
grep -Fq 'let portraitDanmakuTop = topInset + 88' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku must start below the two-row header."
  exit 1
}
grep -Fq 'let portraitDanmakuBandHeight: CGFloat = 96' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku must keep a 96pt independent overlay band."
  exit 1
}
grep -Fq '.frame(width: size.width, height: size.height)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait video layer must keep its full-size centered viewport."
  exit 1
}
grep -Fq 'playerVideoRect.minY >= portraitDanmakuTop + portraitDanmakuBandHeight' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku must only render when a full band fits above the actual video image."
  exit 1
}
grep -Fq 'y: playerVideoRect.minY - portraitDanmakuBandHeight / 2' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku must sit immediately above the actual video image."
  exit 1
}
grep -Fq 'let danmakuStartRatio: CGFloat = 0.12' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must stay in the upper 12-percent region in its assigned container."
  exit 1
}
grep -Fq 'bounds.height * danmakuStartRatio' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku placement must scale with the visible video frame."
  exit 1
}
grep -Fq 'scheduleAutoHide(after: 0.5)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Previous/next episode changes must hide controls after 0.5 seconds."
  exit 1
}
grep -Fq 'private func menuToggleRow' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "More menu must retain the switch-style diagnostic and danmaku entries."
  exit 1
}
# AVPlayer.defaultRate exists after iOS 15 and must always be availability-guarded.
grep -Fq 'if #available(iOS 16.0, *), abs(avPlayer.defaultRate - speed)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "AVPlayer.defaultRate writes must be availability-guarded."
  exit 1
}
grep -Fq 'if #available(iOS 16.0, *) {' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "AVPlayer.defaultRate reads must be availability-guarded."
  exit 1
}
grep -Fq 'defaultRateObservation = avPlayer.observe(\.defaultRate' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "PlayerManager must observe AVKit native defaultRate selection."
  exit 1
}
grep -Fq 'avPlayer.defaultRate = speed' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "The app speed menu must sync into AVPlayer.defaultRate."
  exit 1
}
grep -Fq 'private func resumeAtSelectedSpeed()' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Playback resume must use the selected playback rate."
  exit 1
}
echo "Static iOS 15.0 compatibility and UI regression checks passed."
