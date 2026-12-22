#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

grep -q 'iOS: "15.0"' project.yml || { echo "project.yml must target iOS 15.0"; exit 1; }

# Keep the packaged bundle identity aligned with the release tag before expensive builds.
RELEASE_VERSION="$(tr -d '[:space:]' < .release-version)"
MARKETING_VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION: "\([^"]*\)"/\1/p' project.yml | head -n 1)"
BUILD_VERSION="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION: "\([^"]*\)"/\1/p' project.yml | head -n 1)"
EXPECTED_BUILD_VERSION="${RELEASE_VERSION##*.}"
[ "$MARKETING_VERSION" = "$RELEASE_VERSION" ] || {
  echo "project.yml MARKETING_VERSION ($MARKETING_VERSION) must match .release-version ($RELEASE_VERSION)."
  exit 1
}
[ "$BUILD_VERSION" = "$EXPECTED_BUILD_VERSION" ] || {
  echo "project.yml CURRENT_PROJECT_VERSION ($BUILD_VERSION) must match release build number ($EXPECTED_BUILD_VERSION)."
  exit 1
}
grep -q 'IPHONEOS_DEPLOYMENT_TARGET: "15.0"' project.yml || { echo "missing explicit iOS 15.0 deployment target"; exit 1; }
grep -q '.iOS(.v15)' BeixiaoguoCore/Package.swift || { echo "Core package must support iOS 15"; exit 1; }
grep -q 'exact: "1.1.3"' BeixiaoguoCore/Package.swift || { echo "SDK must be pinned to exact 1.1.3"; exit 1; }
# xcodebuild -resolvePackageDependencies verifies the checksum declared by
# Openhongguo v1.1.3's own binaryTarget manifest.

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
grep -Fq 'private let commonPlaybackRates: [Float] = [1.0, 1.25, 1.5, 2.0, 2.5, 3.0]' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Custom player speed panel must keep its six common presets, including 2.5x."
  exit 1
}
grep -Fq 'step: 0.1' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Fine playback speed control must advance in 0.1x steps."
  exit 1
}
grep -Fq 'private func playbackSpeedSettingsPanel()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Compact playback speed settings panel is missing."
  exit 1
}
grep -Fq 'private func adjustPlaybackSpeed(by delta: Float)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Playback speed must provide 0.1x increment/decrement controls."
  exit 1
}
grep -Fq 'public enum PlaybackSpeedFormatter' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Shared decimal playback speed formatter is missing."
  exit 1
}
grep -Fq 'PlaybackSpeedFormatter.normalized(rate)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Selected playback speeds must be normalized before engine application."
  exit 1
}
grep -Fq 'PlaybackSpeedFormatter.decimalValue(player.speed)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The speed slider must consume the canonical decimal value."
  exit 1
}
python3 - <<'PY'
import re
from pathlib import Path
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()
formatter = manager[manager.index("public enum PlaybackSpeedFormatter"):manager.index("/// Direction sampled while a temporary/locked 2x hold is active.")]
# Match the Swift call independent of line wrapping; formatting must not break the iOS 15 gate.
assert re.search(r'String\s*\(\s*format:\s*"%.2f"', formatter)
assert 'while value.last == "0"' in formatter
assert "PlaybackSpeedFormatter.text(rate)" in screen
assert 'Text("目标/实际倍速：\\(player.speed)×' not in screen
assert 'XCTAssertEqual(PlaybackSpeedFormatter.text(Float(0.90000004)), "0.9×")' in tests
PY
grep -Fq 'toggleDualLock(isLandscape: isLandscape)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain touch/orientation dual lock."
  exit 1
}
grep -Fq 'TVHandoffGlyph()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain local TV handoff."
  exit 1
}
grep -Fq '.frame(width: 22, height: 22)' Beixiaoguo/Views/PlayerScreen.swift || { echo "Local TV glyph visual frame is not explicit."; exit 1; }
grep -Fq '.background(Color.black.opacity(0.62), in: Circle())' Beixiaoguo/Views/PlayerScreen.swift || { echo "Local TV button must match PiP circular background."; exit 1; }
grep -Fq 'overlay(Circle().stroke(Color.white.opacity(0.20), lineWidth: 1))' Beixiaoguo/Views/PlayerScreen.swift || { echo "Local TV button must match PiP outline."; exit 1; }
python3 - <<'PY'
from pathlib import Path
s = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
glyph = s[s.index("private struct TVHandoffGlyph: View"):s.index("private struct AirPlayRouteButton: UIViewRepresentable")]
assert ".frame(width: 24, height: 28)" not in glyph
PY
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
names = ["orientationLockButton()", "rotateButton(isLandscape: true)", "playbackRateButton()", "AirPlayRouteButton", "moreOptionsButton()"]
positions = [row.index(name) for name in names]
assert positions == sorted(positions), "Landscape toolbar order must be lock, rotate, speed, AirPlay, More"
PY
grep -Fq 'AVPlayerLayer' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The custom player must render through AVPlayerLayer."
  exit 1
}
python3 - <<'PY'
from pathlib import Path
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
assert screen.count("AirPlayRouteButton {") == 2, "Landscape and portrait AirPlay must both switch to AVPlayer before presenting routes."
assert "airPlayVideoRequiresAVPlayer" in screen, "AirPlay fallback must keep an explicit diagnostic reason."
PY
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
# The custom AVPlayerLayer player uses one DragGesture with a delayed Task for
# temporary 2x; it must not install competing long-press or tap recognizers.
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
grep -Fq 'x: horizontalInset + 38 + 22' Beixiaoguo/Views/PlayerScreen.swift || { echo "PiP must stay under episode metadata."; exit 1; }
grep -Fq 'lastNonNilEpisodeID' Beixiaoguo/Views/PlayerScreen.swift || { echo "All episode transition paths must be tracked."; exit 1; }
grep -Fq 'let hideAfter = seconds ?? (hideChromeAfterEpisodeChange ? 0.5 : 3.0)' Beixiaoguo/Views/PlayerScreen.swift || { echo "Transition auto-hide must be stable across observer callback order."; exit 1; }
grep -Fq 'if player.isPlaying { scheduleAutoHide() }' Beixiaoguo/Views/PlayerScreen.swift || { echo "Episode identity changes must schedule hide if playback status changed first."; exit 1; }
grep -Fq 'scheduleAutoHide(after: 0.5)' Beixiaoguo/Views/PlayerScreen.swift || { echo "Episode transitions must auto-hide after 0.5s."; exit 1; }
grep -Fq 'if player.doubleSpeedState == .locked && gestureMode != .holding' Beixiaoguo/Views/PlayerScreen.swift || { echo "Locked speed must not pin the toolbar."; exit 1; }
grep -Fq 'private func episodeDrawerOverlay' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait must keep the custom episode drawer."
  exit 1
}
grep -Fq '@GestureState private var isVideoTouchActive = false' Beixiaoguo/Views/PlayerScreen.swift || { echo "Missing gesture cancellation state."; exit 1; }
grep -Fq '.updating($isVideoTouchActive)' Beixiaoguo/Views/PlayerScreen.swift || { echo "DragGesture must update gesture cancellation state."; exit 1; }
if grep -Fq 'LongPressGesture(' Beixiaoguo/Views/PlayerScreen.swift || grep -Fq '.simultaneousGesture(' Beixiaoguo/Views/PlayerScreen.swift; then echo "Competing long-press recognizer is forbidden."; exit 1; fi
grep -Fq 'Task.sleep(nanoseconds: 450_000_000)' Beixiaoguo/Views/PlayerScreen.swift || { echo "Hold must use the agreed 450 ms delay."; exit 1; }
grep -Fq 'cancelInterruptedVideoGesture()' Beixiaoguo/Views/PlayerScreen.swift || { echo "Missing interrupted-gesture cleanup."; exit 1; }
grep -Fq 'player.endHold(direction: holdSwipeDirection)' Beixiaoguo/Views/PlayerScreen.swift || { echo "Hold direction must reach PlayerManager."; exit 1; }
grep -Fq 'case locked' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || { echo "Missing locked 2x state."; exit 1; }
grep -Fq 'public func selectSpeed(_ rate: Float)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || { echo "Menu rate must use explicit selectSpeed."; exit 1; }
grep -Fq 'UNKNOWN(not-AVPlayer-loadedTimeRanges)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Custom high-rate telemetry must not present inactive AVPlayer buffer ranges as active-engine data."
  exit 1
}
grep -Fq 'engine=BeixiaoguoPlaybackCore' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Custom high-rate telemetry must identify the active engine and use its synchronizer clock."
  exit 1
}
grep -Fq 'self.doubleSpeedState == .off' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || { echo "KVO must not poison baseSpeed while held/locked."; exit 1; }
python3 - <<'PY'
from pathlib import Path
s = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
start = s.index("private func installObservers(for item:")
observer = s[start:start + 12000]
assert "self.doubleSpeedState == .off" in observer, "Playback-status KVO must ignore temporary/locked 2x."
assert "self.selectSpeed(selectedRate)" in observer, "External native rate choices must update baseSpeed via selectSpeed."
PY
# Guard pause-only center play affordance and Redfruit-style long-press transitions.
python3 - <<'PY'
from pathlib import Path

screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()

chrome = screen[screen.index("private var shouldShowChrome"):screen.index("private var hasStatusMessage")]
assert "guard gestureMode != .holding else { return false }" in chrome, "Normal chrome must be hidden while holding."
assert "DoubleSpeedHintPill(state: currentHoldPromptState)" in screen, "Missing four-state hold prompt."
assert "DoubleSpeedBottomStatusView(rate: 2.0)" in screen, "Missing bottom 2x status view."
assert "private func doubleSpeedSlimProgressBar()" in screen, "Missing slim hold progress line."

play = screen[screen.index("private func videoArea"):screen.index("private func bottomControls")]
assert "if !player.isPlaying && isVideoFrameReady" in play, "Center play affordance must be paused-only and wait for a frame."
assert "RoundedPlayTriangle(cornerRatio: 0.18)" in play, "Center play affordance must use the rounded vector shape."
assert 'Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")' not in play, "Do not restore a central pause/play toggle."
assert "hideChromeAfterEpisodeChange = false" in play, "Manual play must clear the pending episode-transition flag."

observer = screen[screen.index(".onChange(of: player.isPlaying)"):screen.index(".onChange(of: pictureInPicture.failureMessage)")]
assert "if controlsVisible || hideChromeAfterEpisodeChange" in observer, "Play tap must not flash the chrome back on."

changed = screen[screen.index("private func handleVideoGestureChanged"):screen.index("private func handleVideoGestureEnded")]
hold = changed[changed.index("case .holding:"):changed.index("case .idle, .undecided, .revealOnly:")]
assert "let enterThreshold: CGFloat = 40" in hold and "let exitThreshold: CGFloat = 28" in hold, "Hold confirmation must use 40/28 pt hysteresis."
assert "holdDy <= -enterThreshold" in hold and "holdDy >= enterThreshold" in hold, "Unlocked up / locked down must be the entry directions."
assert "holdDy <= -exitThreshold" in hold and "holdDy >= exitThreshold" in hold, "Hold confirmation must use hysteresis exit thresholds."
assert "enteredConfirm" in hold and "if enteredConfirm" in hold, "Haptics must fire only when entering confirmation."

ended = screen[screen.index("private func handleVideoGestureEnded"):screen.index("private func moveEpisode(")]
reveal = ended[ended.index("case .revealOnly:"):ended.index("case .undecided, .idle:")]
assert "break" in reveal and "player.togglePlayback()" not in reveal, "Preserve first-tap reveal without pause."
undecided = ended[ended.index("case .undecided, .idle:"):ended.index("case .vertical:")]
assert "player.togglePlayback()" in undecided, "Second tap with controls visible must still pause."

manager_hold = manager[manager.index("public func endHold(direction:"):manager.index("private func clearDoubleSpeedStateForDismissal")]
assert "if direction == .down" in manager_hold and "} else if direction == .up {" in manager_hold, "PlayerManager directions must be up-to-lock and down-to-unlock."
assert "testUpLocksAndDownUnlocksWhilePreservingBaseSpeed" in tests, "Missing direction regression test."
assert "manager.endHold(direction: .up)" in tests and "manager.endHold(direction: .down)" in tests, "Tests must cover both hold directions."
assert "private struct RoundedPlayTriangle: Shape" in screen and "path.addArc(tangent1End:" in screen, "Missing rounded iOS 15 vector play shape."
PY
grep -Fq 'public func endHold(direction: PlayerDoubleSpeedHoldDirection = .none)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || { echo "Hold end must encode up/down/release."; exit 1; }
grep -Fq 'scheduleAutoHide()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Completed player interactions must restart the control auto-hide timer."
  exit 1
}
grep -Fq 'flashMessage("亮度' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Brightness feedback must be transient instead of blocking auto-hide."
  exit 1
}
grep -Fq 'scheduleAutoHideAfterSeekResume()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "A resumed horizontal seek must restart auto-hide after playback state settles."
  exit 1
}
if grep -R -n -E 'endHold\(swiped:|holdWasLocked|holdSwiped|上滑松开取消锁定|下滑松开锁定' Beixiaoguo BeixiaoguoCore/Sources --include='*.swift'; then
  echo "Obsolete hold-state APIs or stale labels must not return."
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
grep -Fq 'private func clearCommittedIncomingFrameIfReady()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Incoming cover must be released only for the committed target item."
  exit 1
}
grep -Fq 'if !isEpisodeTransitioning && !waitingForCommittedFrame' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must stay hidden while the committed transition is active."
  exit 1
}

python3 - <<'PY'
from pathlib import Path

screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()
start = screen.index("private func moveEpisode(")
end = screen.index("private func scheduleDoubleSpeedHold()", start)
transition = screen[start:end]

assert "player.captureCurrentVideoFrame()" in transition, "Outgoing video must be snapshotted before the item changes."
assert "outgoingTransitionFrame = outgoingSnapshot" in transition, "Outgoing snapshot must occupy the old slot."
assert "incomingTransitionFrame = incomingPreview" in transition, "Incoming preview must cover the new slot."
assert "committedTargetEpisodeID = targetEpisode.id" in transition, "Committed target identity must be recorded."
assert "player.playEpisode(at: targetIndex)" in transition, "Playback must start immediately in parallel with the slide."
assert "if quickFlick {" in transition, "Fast flicks must use their own duration range."
assert "0.10 + Double(1 - flickIntensity) * 0.04" in transition, "Fast flicks must settle within 100–140 ms."
assert "0.16 + Double(remainingRatio) * 0.06" in transition, "Slow drags must settle within 160–220 ms."
assert "predictedVelocityDelta >= max(size.height * 0.18, CGFloat(80))" in screen, "Flick timing must derive from predicted initial velocity."
assert "Task.sleep(nanoseconds: 110_000_000)" not in transition, "The old 110 ms pre-transition sleep must stay removed."
assert "player.playbackIsActivelyPlaying" in screen and "timeControlStatus == .playing" in manager, "Ready fallback must use the active engine while preserving the AVPlayer path on iOS 15/16."
assert "frameDeadline" not in transition, "The incoming cover must not be released by an arbitrary timer."
assert "transition-timeout-no-fail-open" in transition, "A target without committed presentation must remain covered."
clear_start = screen.index("private func clearCommittedIncomingFrameIfReady()")
clear_end = screen.index("private func moveEpisode(", clear_start)
clear_method = screen[clear_start:clear_end]
assert "player.firstFrameCommitted" in clear_method
assert "player.presentationIdentityMatchesCurrentPlayback" in clear_method
assert "player.videoPresentationLayoutCommitted" in clear_method
assert "player.playbackIsActivelyPlaying" not in clear_method, "Playing intent is not proof of first-frame presentation."
assert "episodePreviewSurface(" in screen, "Adjacent slots need image and poster fallbacks."
assert "danmakuOverlayGateIsOpen" in screen, "Danmaku must use the session-bound committed-frame gate."
assert "episodeTransitioning: isEpisodeTransitioning || waitingForCommittedFrame" in screen
assert "atTopBoundary" in screen and "atBottomBoundary" in screen and "dy * 0.30" in screen, "Episode edges need rubber-band resistance."
assert "hitTopBoundary || hitBottomBoundary" in screen, "First/last episode drags must return without a commit."
assert "func episodePreviewWindowIndices" in manager, "Preview memory must be bounded to the three-episode window."
assert "CGSize(width: 540, height: 960)" in manager, "Preview extraction must be capped at 540 x 960."
assert "copyPixelBuffer(" in manager and "createCGImage(" in manager, "Outgoing frame capture must downscale before CGImage creation."
assert "testPreviewWindowContainsOnlyImmediateNeighbors" in tests, "Missing preview-window regression tests."
PY
grep -Fq 'mediaPrefetchEnabled' BeixiaoguoCore/Sources/BeixiaoguoCore/PlaybackLab.swift || {
  echo "Resource prewarm and media-body RAM prefetch must have independent configuration."
  exit 1
}

python3 - <<'PY'
from pathlib import Path

manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
lab = Path("Beixiaoguo/Views/PlaybackLabView.swift").read_text()
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
start = manager.index("private func schedulePrewarm()")
end = manager.index("private static func mib(", start)
prewarm = manager[start:end]
activationStart = manager.index("private func activateCustomMP4EngineIfEligible(")
activationEnd = manager.index("private func waitUntilReadyToPlay(", activationStart)
activation = manager[activationStart:activationEnd]
assert "PlaybackEngineRouter.route(" in activation, "PlaybackEngineRouter must make the actual activation decision, not only populate diagnostics."
assert "route.engine == .beixiaoguoPlaybackCore" in activation, "Custom engine must only activate when the router selects it."
assert "let windowedSource = MP4ByteSourceWindowCache(source: loader)" in activation, "Custom engine must consume the active RAM-backed StreamLoader through the bounded window cache."
demux_open = activation.index("let demuxer = try await MP4SampleTableDemuxer.open(source: windowedSource)")
generation_check = activation.index("guard requestGeneration == generation", demux_open)
engine_construct = activation.index("engine = try CustomMP4Engine(", demux_open)
assert demux_open < generation_check < engine_construct, "A stale episode must be rejected after demuxing and before binding the shared PiP clock/renderer."
layer_guard = activation.index("if !preservingPiPLayer")
start_play = activation.index("try engine.start(")
assert layer_guard < start_play, "An active PiP display layer must not be cleared after engine startup begins."
layer_guard_body = activation[layer_guard:start_play]
assert "sampleBufferDisplayLayer = nil" in layer_guard_body and "sampleBufferPresentationSize = nil" in layer_guard_body, "Only non-PiP transitions may publish a nil display layer."
pitchStart = manager.index("public func setAudioPitchExperimentMode(")
pitchEnd = manager.index("private func applyAudioPitchExperiment(", pitchStart)
pitchSetter = manager[pitchStart:pitchEnd]
assert "customMP4Engine != nil" in pitchSetter and "loadEpisode(" in pitchSetter, "Changing pitch A/B while custom playback is active must rebuild the current engine."
assert "resumeAt: resumeAt" in pitchSetter and "shouldAutoplay: shouldResume" in pitchSetter, "Pitch A/B rebuild must preserve position and paused/playing state."
assert "private var prewarmTaskID: UUID?" in manager, "Prewarm runs need unique task identity."
assert "defer {" in prewarm and "self.prewarmTaskID == runID" in prewarm, "Every prewarm exit must clear only its own task."
assert "!self.playbackIsActivelyPlaying" in prewarm, "Prewarm must wait for the active playback engine."
assert "self.playbackIsActivelyPlaying" in prewarm, "Prewarm may only begin body caching during active playback."
assert "self.avPlayer.timeControlStatus" not in prewarm and "self.avPlayer.rate" not in prewarm, "Prewarm must not inspect the inactive compatibility AVPlayer while the custom engine is active."
assert 'statusRow("RAM 缓存预算", "\\(activeConfig.ramLimitMiB) MiB")' in lab, "Live status must show the applied cache budget, not the editing draft."
assert "有修改尚未应用" in lab, "Pending Playback Lab settings must be visible."
assert "20 秒表示要多等 20 秒" in lab, "The wait slider must explain that larger delay values slow prewarm."
assert "HLS 分片正文尚未预取" in lab, "HLS zero-byte status must not be confused with MP4 cache failure."
PY
grep -Fq 'Toggle("同时预下载视频正文到 RAM"' Beixiaoguo/Views/PlaybackLabView.swift || {
  echo "Playback Lab must expose the independent media-body prefetch switch."
  exit 1
}
grep -Fq 'onVideoRectChange: { rect in' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must follow the actual AVPlayerLayer video rect."
  exit 1
}
grep -Fq '.position(x: effectiveVideoRect.midX, y: effectiveVideoRect.midY)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku must be aligned to the engine-specific effective video image bounds."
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
grep -Fq 'let portraitDanmakuCanSitAboveVideo =' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku must choose between the top band above video and the safe top inside full-height video."
  exit 1
}
grep -Fq 'let portraitDanmakuOverlayCenterY = portraitDanmakuCanSitAboveVideo' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait danmaku placement must retain the above-video layout when space exists and use an in-video fallback otherwise."
  exit 1
}
grep -Fq 'eligible-portrait-inside-video-top' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait geometry diagnostics must identify the in-video fallback instead of reporting the overlay as ineligible."
  exit 1
}
grep -Fq 'placement=\(placement)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Portrait overlay mount diagnostics must state which placement branch was used."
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
grep -Fq 'private func resumeAtSelectedSpeed(path:' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "Playback resume must keep a path-tagged startup entry point."
  exit 1
}

# More menu must size to the active page's content, not stretch to the old
# 76%-of-screen viewport. Overflow alone uses the capped scroll region.
python3 - <<'PY'
from pathlib import Path
s = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
overlay = s[s.index("private func moreMenuOverlay"):s.index("private var moreMenuContentHeight")]
panel = s[s.index("private var moreMenuContentHeight"):s.index("private var menuPageTitle")]
row = s[s.index("private func menuRow("):s.index("private func menuChoiceRow(")]
choice = s[s.index("private func menuChoiceRow("):s.index("private func menuToggleRow(")]
toggle = s[s.index("private func menuToggleRow("):s.index("private func statusOverlay(")]
assert "size.height - topInset - bottomInset - 58" in overlay
assert "0.76" not in overlay and ".frame(maxHeight:" not in overlay
assert "private var moreMenuContentHeight: CGFloat" in s
assert ".frame(height: visibleBodyHeight)" in panel
assert ".frame(height: fixedHeaderHeight + visibleBodyHeight)" in panel
assert ".frame(width: min(CGFloat(248), size.width - horizontalInset * 2))" in overlay
assert "ScrollView(.vertical, showsIndicators: moreMenuContentHeight > visibleBodyHeight)" in panel
assert "showsIndicators: false" not in panel
assert "moreMenuSectionGap * 2" in panel
assert ".frame(height: moreMenuRowHeight)" in row
assert ".frame(height: moreMenuChoiceRowHeight)" in choice
assert '.frame(height: moreMenuRowHeight)' in toggle
assert 'isCheckingForUpdates ? "正在检测更新…" : "检测更新"' in panel
assert 'isCheckingForUpdates ? "正在检查更新…" : "检查更新"' not in panel
PY

# Playback Core foundation and the user's persistent engine A/B preference.
grep -Fq '.library(name: "BeixiaoguoPlaybackCore", targets: ["BeixiaoguoPlaybackCore"])' BeixiaoguoCore/Package.swift || {
  echo "The independent BeixiaoguoPlaybackCore product must remain available."
  exit 1
}
grep -Fq '.target(name: "BeixiaoguoPlaybackCore")' BeixiaoguoCore/Package.swift || {
  echo "The independent BeixiaoguoPlaybackCore target is missing."
  exit 1
}
grep -Fq '"BeixiaoguoPlaybackCore",' BeixiaoguoCore/Package.swift || {
  echo "BeixiaoguoCore must link the Playback Core module."
  exit 1
}
grep -Fq 'PlaybackPTSReorderBuffer' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackScheduling.swift || {
  echo "Missing bounded PTS reorder buffer."
  exit 1
}
grep -Fq 'PlaybackDisplayScheduler' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackScheduling.swift || {
  echo "Missing post-decode display scheduler."
  exit 1
}
grep -Fq 'enginePolicy' BeixiaoguoCore/Sources/BeixiaoguoCore/PlaybackLab.swift || {
  echo "Playback Lab engine policy must be persisted in Codable settings."
  exit 1
}
grep -Fq 'testPlaybackLabEnginePolicyRoundTripsAndLegacySettingsDefaultToAutomatic' BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift || {
  echo "Missing Playback Lab policy migration and persistence test."
  exit 1
}
grep -Fq 'Text("仅使用 AVPlayer")' Beixiaoguo/Views/PlaybackLabView.swift || {
  echo "Playback Lab must expose the AVPlayer-only A/B strategy."
  exit 1
}
grep -Fq 'player.completePlaybackDiagnosticReport' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player More menu must provide a complete copyable diagnostic report."
  exit 1
}
grep -Fq 'customEngineEligible: customMP4Engine != nil' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "PlayerManager must route only after a live CustomMP4Engine instance is registered."
  exit 1
}
grep -Fq 'let windowedSource = MP4ByteSourceWindowCache(source: loader)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift &&
grep -Fq 'let demuxer = try await MP4SampleTableDemuxer.open(source: windowedSource)' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift &&
grep -Fq 'playbackClock: reusedPiPContext?.clock' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift &&
grep -Fq 'videoRenderer: reusedPiPContext?.videoRenderer' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "PlayerManager must separate async demuxing from constructing an engine with a reused PiP clock/renderer."
  exit 1
}
grep -Fq 'sampleBufferDisplayLayer: player.sampleBufferDisplayLayer' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "PlayerScreen must attach the active custom AVSampleBufferDisplayLayer."
  exit 1
}
grep -Fq 'onDisplayTick: { player.displayTick(refreshRate: $0) }' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "PlayerScreen display refresh must pass the measured cadence to the custom engine displayTick."
  exit 1
}
grep -Fq 'sampleBufferPresentationSize: player.sampleBufferPresentationSize' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "PlayerScreen must pass real custom video dimensions to the danmaku/display geometry."
  exit 1
}
grep -Fq 'CMVideoFormatDescriptionGetPresentationDimensions' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxMP4PlaybackPipeline.swift || {
  echo "Custom presentation size must respect pixel aspect ratio and clean aperture."
  exit 1
}
grep -Fq 'let videoAspect = presentationSize.width / presentationSize.height' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "SampleBuffer content geometry must match resizeAspect letterboxing."
  exit 1
}
python3 - <<'PY'
from pathlib import Path
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
sample_layer_host = screen[screen.index("private final class PlayerLayerView"):screen.index("private struct PlayerLayerSurface")]
assert "sampleBufferLayer.status == .rendering" in sample_layer_host, "The iOS 15 SampleBuffer path must use a deployment-compatible renderer readiness signal."
surface_start = screen.index("private struct PlayerLayerSurface")
surface_end = screen.index("private struct DanmakuRenderItem", surface_start)
surface = screen[surface_start:surface_end]
assert surface.count("presentationSize: sampleBufferPresentationSize") == 2, "Both makeUIView and updateUIView must pass SampleBuffer presentation geometry."
assert "presentationSize: nil" in surface, "SampleBuffer teardown must clear presentation geometry."
assert "sampleBufferLayer.observe(" not in sample_layer_host and "sampleBufferLayer.isReadyForDisplay" not in sample_layer_host, "Do not use the iOS 17.4-only SampleBuffer isReadyForDisplay API on the iOS 15 target."
assert "playerLayer.observe(\\.isReadyForDisplay" in sample_layer_host, "Preserve the AVPlayerLayer readiness observation for AVPlayer fallback."
PY
grep -Fq 'AVSampleBufferDisplayLayer' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The player UI must preserve a dedicated sample-buffer rendering surface."
  exit 1
}
grep -Fq 'fallbackToAVPlayer' BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift || {
  echo "The custom engine must retain an AVPlayer fallback path."
  exit 1
}

# M0 compressed-sample demux, VideoToolbox decode and shared sample-buffer clock.
grep -Fq 'AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/AVAssetReaderMP4Demuxer.swift || {
  echo "M0 demuxer must preserve compressed samples with nil outputSettings."
  exit 1
}
grep -Fq 'CMSampleBufferGetDecodeTimeStamp' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/AVAssetReaderMP4Demuxer.swift || {
  echo "M0 demuxer must preserve DTS."
  exit 1
}
grep -Fq 'kCMSampleAttachmentKey_NotSync' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/AVAssetReaderMP4Demuxer.swift || {
  echo "M0 demuxer must preserve sync-sample metadata."
  exit 1
}
grep -Fq 'VTDecompressionSessionCreate' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxDecoder.swift || {
  echo "Missing VideoToolbox decompression session."
  exit 1
}
python3 - <<'PY'
from pathlib import Path

decoder = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxDecoder.swift").read_text()
availability = "if #available(iOS 17.0, *) {"
enable_key = "kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder"
runtime_key = "kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder"
assert "VTDecompressionSessionCreate" in decoder, "Missing VideoToolbox decompression session."
assert "VTIsHardwareDecodeSupported(codec)" in decoder, "Hardware codec capability must be reported using the public API."
assert enable_key in decoder, "iOS 17+ must opportunistically request hardware acceleration."
enable_position = decoder.index(enable_key)
enable_guard = decoder.rfind(availability, 0, enable_position)
assert enable_guard >= 0, "The iOS 17+ Enable key must be availability guarded."
assert "decoderSpecification = nil" in decoder, "iOS 15–16 must use the system-default decoder specification."
assert decoder.index("decoderSpecification = nil") > enable_position, "The iOS 15–16 nil branch must follow the iOS 17+ request."
assert runtime_key in decoder, "The iOS 17+ runtime hardware property must remain observable."
runtime_position = decoder.index(runtime_key)
runtime_guard = decoder.rfind(availability, 0, runtime_position)
assert runtime_guard >= 0, "The runtime hardware property must be availability guarded."
assert "kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder" not in decoder, "Do not force hardware decoder creation."
assert "系统默认硬解（codec 支持：" in decoder, "iOS 15–16 diagnostics must distinguish codec capability from runtime proof."
print("VideoToolbox iOS 15/16 default and iOS 17+ opportunistic hardware guards passed.")
PY
grep -Fq 'AVSampleBufferAudioRenderer' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift || {
  echo "Missing Sample Buffer audio renderer."
  exit 1
}
grep -Fq 'AVSampleBufferRenderSynchronizer' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift || {
  echo "Missing shared Sample Buffer synchronizer."
  exit 1
}
grep -Fq 'AVSampleBufferDisplayLayer' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift || {
  echo "The video output must remain AVSampleBufferDisplayLayer."
  exit 1
}
grep -Fq 'sampleBufferRenderer.enqueue' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift || {
  echo "iOS 17+ Sample Buffer renderer path is missing."
  exit 1
}
grep -Fq 'displayLayer.enqueue' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift || {
  echo "iOS 15/16 Sample Buffer display-layer path is missing."
  exit 1
}
if grep -Eqi 'libmpv|mpv\.xcframework' BeixiaoguoCore/Package.swift; then
  echo "Heavy third-party playback engines are prohibited."
  exit 1
fi

grep -Fq 'AVPictureInPictureController.ContentSource(' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferPiP.swift || {
  echo "Missing native Sample Buffer PiP content source."
  exit 1
}
grep -Fq 'AVPictureInPictureSampleBufferPlaybackDelegate' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferPiP.swift || {
  echo "Missing the complete system Sample Buffer PiP delegate."
  exit 1
}
grep -Fq 'skipByInterval skipInterval' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferPiP.swift || {
  echo "Sample Buffer PiP must route skip commands through the shared seek callback."
  exit 1
}
grep -Fq 'controller.invalidatePlaybackState()' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferPiP.swift || {
  echo "Sample Buffer PiP state must be invalidated after time/rate changes."
  exit 1
}

echo "Static iOS 15.0 compatibility and UI regression checks passed."


# Guard all primary feed tabs against nested lazy stacks, multiple cell triggers,
# variable-height pagination footers, and per-item published mutations.
python3 - <<'PY'
from pathlib import Path

discover = Path("Beixiaoguo/Views/DiscoverView.swift").read_text()
ranking = Path("Beixiaoguo/Views/RankingView.swift").read_text()
new_releases = Path("Beixiaoguo/Views/NewReleasesView.swift").read_text()
components = Path("Beixiaoguo/Views/Components.swift").read_text()
model = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()

for name, source in [("Discover", discover), ("Ranking", ranking), ("New Releases", new_releases)]:
    assert "LazyVStack" not in source, f"{name} must not wrap its poster grid in an outer LazyVStack."
    assert "VStack(alignment: .leading" in source, f"{name} must use a regular outer VStack."
    assert "PaginationFooter(" in source, f"{name} must use the shared fixed-height footer."
    assert "return index == max(total - 4, 0)" in source, f"{name} must use one prefetch threshold card."
    assert "index >= " not in source, f"{name} must not use a multi-card pagination threshold."
    assert ".refreshable" in source, f"{name} must retain pull-to-refresh."

assert "frame(height: 56)" in components, "Pagination footer height must remain fixed at 56 pt."
assert "ProgressView(\"正在加载更多…\")" in components
assert "Label(title, systemImage: \"arrow.clockwise\")" in components
assert "Color.clear" in components, "Idle footer must preserve the fixed geometry."
assert ".aspectRatio(0.72, contentMode: .fit)" in components
assert "CoverImage(url: coverURL)" in components, "Poster cover must render inside the fixed geometry overlay."
assert "recommendations.append(contentsOf: newItems)" in model
assert "rankingItems.append(contentsOf: newItems)" in model
assert "newReleases.append(contentsOf: newItems)" in model
assert "rankingLoadFailed" in model and "newReleasesLoadFailed" in model
assert "rankingLoadFailed = !reset" in model and "newReleasesLoadFailed = !reset" in model
assert "self.recommendations = newItems" in model
assert "self.rankingItems = newItems" in model
assert "self.newReleases = newItems" in model
assert "homeLoadFailed = !reset" in model
assert "private static let keyFormatter" in new_releases
assert new_releases.count("DateFormatter()") == 3, "DateFormatter instances must be static and reused."
print("iOS 15 three-tab layout, pagination, refresh and poster geometry regression checks passed.")
PY


# Guard tab-feed startup against SwiftUI view-task cancellation.
python3 - <<'PY'
from pathlib import Path

model = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()
discover = Path("Beixiaoguo/Views/DiscoverView.swift").read_text()
ranking = Path("Beixiaoguo/Views/RankingView.swift").read_text()
new_releases = Path("Beixiaoguo/Views/NewReleasesView.swift").read_text()

for marker in [
    "private var homeRequestTask: Task<Void, Never>?",
    "private var rankingRequestTask: Task<Void, Never>?",
    "private var newReleasesRequestTask: Task<Void, Never>?",
    "private var hotSearchRequestTask: Task<Void, Never>?",
]:
    assert marker in model, f"Missing AppModel-owned request task: {marker}"
assert "Self.isRequestCancellation(error)" in model
assert "NSURLErrorCancelled" in model and "error is CancellationError" in model
assert "private(set) var homeError: String?" in model
assert "private(set) var rankingError: String?" in model
assert "private(set) var newReleasesError: String?" in model
assert ".task { await model.loadHome() }" not in discover
assert ".task { if model.rankingItems.isEmpty" not in ranking
assert ".task { if model.newReleases.isEmpty" not in new_releases
assert ".onAppear { Task { await model.loadHome() } }" in discover
assert ".onAppear { Task { await model.loadRanking() } }" in ranking
assert ".onAppear { Task { await model.loadNewReleases() } }" in new_releases
assert ".refreshable" in discover and ".refreshable" in ranking and ".refreshable" in new_releases
assert "model.lastError" not in discover + ranking + new_releases
for name in ["homeRequestID", "rankingRequestID", "newReleasesRequestID", "hotSearchRequestID"]:
    assert name in model, f"Missing request identity cleanup guard: {name}"
print("iOS 15 feed startup/cancellation regression checks passed.")
PY

# Guard PlaybackLabView direct observation and StreamLoader soft prewarm contract.
grep -Fq '@ObservedObject private var player: PlayerManager' Beixiaoguo/Views/PlaybackLabView.swift || {
  echo "PlaybackLabView must directly observe PlayerManager."
  exit 1
}
grep -Fq '@ObservedObject private var playbackLab: PlaybackLabStore' Beixiaoguo/Views/PlaybackLabView.swift || {
  echo "PlaybackLabView must directly observe PlaybackLabStore."
  exit 1
}
if grep -Fq 'model.player.' Beixiaoguo/Views/PlaybackLabView.swift; then
  echo "PlaybackLabView must read observed player directly instead of nested model.player."
  exit 1
fi
grep -Fq 'retainedPreviousDepth' BeixiaoguoCore/Sources/BeixiaoguoCore/PlaybackLab.swift || {
  echo "PlaybackLabConfig must retain previous watched episodes."
  exit 1
}
grep -Fq 'withFile(soft: true)' BeixiaoguoCore/Sources/BeixiaoguoCore/StreamLoader.swift || {
  echo "StreamLoader.preload must use soft file probing to avoid poisoning playback."
  exit 1
}


# Guard the version-specific high-rate playback mitigation.
python3 - <<'PY'
from pathlib import Path

manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
pipeline = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxMP4PlaybackPipeline.swift").read_text()
playback_engine = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackEngine.swift").read_text()
pipeline_tests = Path("BeixiaoguoCore/Tests/BeixiaoguoPlaybackCoreTests/VideoToolboxMP4PlaybackPipelineTests.swift").read_text()
load_start = manager.index("private func loadEpisode(")
load = manager[load_start:manager.index("private func seekAVPlayer(", load_start)]
begin = manager[manager.index("public func beginVideoFrameCapture()"):manager.index("/// Capture the currently displayed frame")]
end = manager[manager.index("public func endVideoFrameCapture()"):manager.index("/// Capture the currently displayed frame")]
gate = manager[manager.index("private var shouldDeferPreviewExtractionForHighRate"):manager.index("private func updatePreviewExtractionForSpeed()")]
preview = manager[manager.index("private func updatePreviewExtractionForSpeed()"):manager.index("private func extractFirstFramePreview(")]
extract = manager[manager.index("private func extractFirstFramePreview("):manager.index("private func cancelPreviewGenerationWork(")]
output_start = manager.index("private func prepareAVPlayerItemVideoOutput(")
output_end = manager.index("private func activateAVPlayerFallbackItem(", output_start)
avplayer_output = manager[output_start:output_end]
custom_start = manager.index("private func activateCustomMP4EngineIfEligible(")
custom_end = manager.index("private func prepareAVPlayerItemVideoOutput(", custom_start)
custom_activation = manager[custom_start:custom_end]
fallback_start = manager.index("private func activateAVPlayerFallbackItem(")
fallback_end = manager.index("private func waitUntilReadyToPlay(", fallback_start)
fallback = manager[fallback_start:fallback_end]

# Keep v1.0.50 engine selection and lifecycle behavior; this PR instruments danmaku only.
assert "await stopCustomMP4EngineAndWait()" in load, "Episode switch must await the outgoing engine teardown."
assert "fallbackAVPlayerItem = item" in load, "Keep the AVPlayer item for safe fallback."
assert load.index("activateCustomMP4EngineIfEligible(") < load.index("activateAVPlayerFallbackItem("), "Automatic MP4 must retain custom-first routing; AVPlayer-only still uses fallback."
assert "ios15_custom_core_preflight" not in load, "Do not ship the disproven speculative iOS 15 preflight."
assert "waitUntilReadyToPlay(" not in load, "Automatic custom-first startup must not preflight AVPlayer."
assert "await engine.stopAndWait()" in custom_activation, "Stale/failed custom pipelines must drain before fallback."
sample_layer_host = screen[screen.index("private final class PlayerLayerView"):screen.index("private struct PlayerLayerSurface")]
assert "playerLayer.player?.currentItem?.status == .readyToPlay" in sample_layer_host, "AVPlayer readiness must be rechecked against the replacement item's status."
assert "(!ready || !self.isLoading)" in sample_layer_host, "An outgoing AVPlayer frame must not satisfy the incoming episode's loading gate."
assert "await engine.stopAndWait()" in manager[manager.index("public func fallbackToAVPlayer("):manager.index("/// Explicit speed-menu selection")], "Runtime fallback must await old-engine teardown."
assert "self.generation == observedGeneration" in manager[manager.index("private func installObservers(for item: AVPlayerItem)"):manager.index("private func saveProgress(at seconds: Double)")], "AVPlayer callbacks must be session-isolated."
assert "self.fallbackAVPlayerItem === item" in manager[manager.index("private func installObservers(for item: AVPlayerItem)"):manager.index("private func saveProgress(at seconds: Double)")], "Item callbacks must be identity-isolated."

# iOS 16+ uses the prior permanent BGRA output only after AVPlayer is selected.
assert "kCVPixelFormatType_32BGRA" in avplayer_output, "iOS 16+ fallback must keep its BGRA output."
assert "item.add(output)" in avplayer_output, "AVPlayer fallback must attach the pixel output."
assert "currentVideoOutputItem = item" in avplayer_output, "Output must be associated with the fallback item."
assert "prepareAVPlayerItemVideoOutput(item)" in fallback, "Fallback must configure the compatible frame output."
assert "kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange" not in avplayer_output
assert "CUSTOM_MEDIA_METADATA" in custom_activation, "Custom-first startup must log custom-source metadata without AVPlayer preflight."
assert "playbackStateDiagnosticDescription" in custom_activation, "Custom startup must record the initial engine state."

# The output slot gate reserves bounded decoded-image capacity until render/drop.
assert "outputFrameSlotGate" in pipeline, "VideoToolbox pipeline needs an overall decoded-frame lifetime gate."
assert "await outputFrameSlotGate.acquire()" in pipeline, "Decode must acquire decoded-frame capacity before submitting samples."
assert "onFrameSlotReleased: {" in pipeline and "await outputGate.release()" in pipeline, "Rendering/dropping must return decoded-frame capacity."
assert "releaseFramePermits(releaseOutputSlot: !shouldQueueFrame)" in pipeline, "Preroll/failure outputs must release slots; queued frames keep them."
assert "func testOutputFrameSlotGateBackpressuresUntilSlotIsReleased" in pipeline_tests, "Missing bounded output-gate regression test."
assert "peakBufferedFrameCount" in pipeline and "decodedVideoQueueCapacity" in manager, "Queue capacity/peak observations must remain wired."
assert "shouldReassertClock" in playback_engine and "currentVideo.isClockStarted" in playback_engine, "Rate-change recovery must only reassert a previously started clock."
assert "!userPaused && !seeking" in playback_engine, "Rate-change recovery must not undo explicit pause or seek."
assert "public func stopAndWait() async" in playback_engine and "await outgoingEngine?.stopAndWait()" in manager, "Lifecycle transitions must await old engine teardown."

# iOS 15 must use temporary NV12 only after vertical gesture intent.
assert "if #available(iOS 16.0, *) { return }" in begin
assert "kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange" in begin
assert "item.add(output)" in begin
assert "if #available(iOS 16.0, *) { return }" in end
assert "currentVideoOutputItem?.remove(output)" in end
assert "player.beginVideoFrameCapture()" in screen
assert "player.endVideoFrameCapture()" in screen

# The >2x neighbor-decode pause is iOS 15-only; iOS 16+ keeps the former behavior.
assert "if #available(iOS 16.0, *) { return false }" in gate
assert "return speed > 2.0" in gate
assert "if shouldDeferPreviewExtractionForHighRate" in preview
assert "!shouldDeferPreviewExtractionForHighRate" in extract
assert "cancelAllCGImageGeneration()" in preview

# Diagnostics observe the current player/loader only; do not add a render-path output tap.
assert "numberOfDroppedVideoFrames" in screen, "Diagnostics must expose dropped video frames when available."
assert "avPlayerRate=" in manager, "Diagnostics must expose the actual AVPlayer rate independently of the active engine rate."
assert "reasonForWaitingToPlay" in screen, "Diagnostics must expose the AVPlayer wait reason."
assert manager.count("AVPlayerItemVideoOutput(pixelBufferAttributes: [") == 2, "Keep exactly the legacy iOS 15 NV12 and iOS 16+ BGRA output instances."
stream = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/StreamLoader.swift").read_text()
assert "STREAM_RANGE window=1s" in stream, "Missing one-second Range telemetry."
assert "data.requestedOffset" in stream and "prefixDeliveredBytes" in stream and "networkDeliveredBytes" in stream, "Missing Range and prefix/CDN counters."
resume = manager[manager.index("private func resumeAtSelectedSpeed"):manager.index("private func recordPlaybackTelemetry")]
assert "avPlayer.playImmediately(atRate: speed)" in resume, "Default iOS 15 startup must remain playImmediately."
assert 'path == "resume_new_item" && startupExperimentMode == .standardRate' in resume, "Startup experiment must be opt-in and new-item-only."
assert "avPlayer.rate = speed" in resume, "Missing opt-in standard-rate experiment."
assert "audioPitchExperimentMode: PlaybackAudioPitchExperiment = .systemDefault" in manager, "Audio experiment must default to system behaviour."

assert "PLAYBACK_SAMPLE path=high_rate" in manager, "Missing wall-clock high-rate playback sampling."
assert "DispatchSource.makeTimerSource(queue: .main)" in manager, "High-rate sampling must use a wall-clock timer, not only media-time callbacks."
assert "PlaybackRateSampler" in manager, "Rate sampling must be identity-aware."
assert "sessionID=" in manager and "episodeID=" in manager and "engineID=" in manager, "Rate samples must identify their playback timeline."
assert "observedMediaRate=" in manager and "bufferAhead=" in manager, "High-rate sampling must expose media-time progress and buffer depth."
assert "task_vm_info_data_t" in manager and "TASK_VM_INFO" in manager and "processPhysFootprint=" in manager, "Diagnostics must report process physical footprint when available."
assert "decodedVideoQueueCapacity" in manager and "peakDecodedQueueFrames=" in manager, "Diagnostics must distinguish queue depth from capacity and peak."
assert "droppedDecodedFramesSource=displaySchedulerSkippedOlderDuePresentationFrames" in manager, "Dropped-frame telemetry must identify scheduler skips separately from decoder failures."
assert "PLAYBACK_RATE_CHANGE_RESULT" in manager, "Playback rate changes must record actual engine state after application."
print("OS-specific high-rate playback and diagnostic regression checks passed.")
PY

echo "Static iOS 15.0 compatibility and UI regression checks passed."

# Danmaku is driven by the engine-neutral media clock, never by AVPlayerItem's synchronized layer.
grep -Fq 'PlaybackMediaClock' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Danmaku overlay must consume the shared PlaybackMediaClock."
  exit 1
}
grep -Fq 'RenderSynchronizerMediaClock' BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackMediaClock.swift || {
  echo "Sample Buffer engine must expose its synchronizer as PlaybackMediaClock."
  exit 1
}
if grep -Fq 'AVSynchronizedLayer(playerItem:' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "DanmakuDrawingView must not bind its timeline to AVPlayerItem."
  exit 1
fi


# ProMotion danmaku is rendered by Core Animation, not per-frame Swift mutations.
grep -Fq '<key>CADisableMinimumFrameDurationOnPhone</key><true/>' Beixiaoguo/Info.plist || {
  echo "The iPhone target must opt in to ProMotion frame durations."
  exit 1
}
python3 - <<'PY'
from pathlib import Path

screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
start = screen.index("private final class DanmakuDrawingView")
end = screen.index("private enum DoubleSpeedHoldPromptState", start)
danmaku = screen[start:end]
assert "private let animationContainer = CALayer()" in danmaku
assert "animationContainer.speed = Float(max(0, rate))" in danmaku
assert "animationContainer.timeOffset = mediaTime" in danmaku
assert "animationContainer.beginTime = parentNow" in danmaku
assert 'CABasicAnimation(keyPath: "position.x")' in danmaku
assert "animation.beginTime = max(1e-6, flight.enteredAt)" in danmaku, "Zero-time animations must avoid Core Animation beginTime == 0 semantics."
assert "animation.preferredFrameRateRange" in danmaku
assert "driftThreshold = max(0.30, 0.25 * max(1.0, observedRate))" in danmaku
assert "layer.convertTime(CACurrentMediaTime(), from: nil)" in danmaku
assert "DanmakuSchedulePolicy.shouldSchedule(" in danmaku
assert "DanmakuSchedulePolicy.oldestRetainedEntry(" in danmaku
assert "engineChanged = sourceEngineID != engineID" in danmaku
assert "engineID != nextEngineID" in screen
assert "DANMAKU_RENDER_TICK" in danmaku and "link.isPaused" in danmaku
assert "displayLinkPaused=\\(displayLink?.isPaused ?? false)" in danmaku
assert "UIGraphicsImageRenderer" in danmaku and "NSShadow()" in danmaku
assert "CATextLayer" not in danmaku
assert "link.targetTimestamp" in danmaku
assert "CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)" in danmaku
assert "minimum: 80" in danmaku and "maximum: 120" in danmaku and "preferred: 120" in danmaku
assert "private func update(_ textLayer" not in danmaku

manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
snapshot_start = manager.index("public func playbackDiagnosticSnapshot()")
snapshot_end = manager.index("public var playbackTelemetryReport", snapshot_start)
snapshot = manager[snapshot_start:snapshot_end]
assert "danmakuEnabled=" in snapshot and "danmakuCount=" in snapshot
assert "danmakuLoadStatus=" in snapshot and "danmakuRequestID=" in snapshot
assert "danmakuOverlayGate=" in snapshot and "danmakuRender=" in snapshot and "danmakuClockTime=" in snapshot
assert "DANMAKU_LOAD_START" in manager and "DANMAKU_PAGE" in manager
assert "DANMAKU_LOAD_COMPLETE" in manager and "DANMAKU_LOAD_FAILED" in manager
assert "private func recordDanmakuDiagnostic(_ message: String)" in manager
assert "recordPlaybackTelemetry(message)" in manager[manager.index("private func recordDanmakuDiagnostic("):manager.index("private func loadDanmaku(")]
assert "reportDanmakuOverlayGateDiagnostic" in manager and "reportDanmakuRenderDiagnostic" in manager
assert "self.generation == requestGeneration" in manager[manager.index("private func loadDanmaku("):manager.index("private func schedulePrewarm(")]

overlay_start = screen.index("private struct DanmakuOverlay")
overlay_end = screen.index("private final class DanmakuDisplayLinkProxy", overlay_start)
overlay = screen[overlay_start:overlay_end]
assert "@ObservedObject var player: PlayerManager" not in overlay
assert "func needsRefresh(" in overlay and "guard context.coordinator.needsRefresh(" in overlay
assert "view.onDiagnostic" in overlay
assert "reportDiagnostic(_ phase: String)" in danmaku
assert "activeLayers=\\(activeLayers.count)" in danmaku
assert "displayLink=\\(displayLink == nil ? \"stopped\" : \"running\")" in danmaku
assert "reportDanmakuOverlayGateDiagnostic" in screen
assert "previousRectWasValid" in screen and "onVideoRectChange?(rect)" in screen
surface_start = screen.index("private struct PlayerLayerSurface")
surface_end = screen.index("private struct DanmakuRenderItem", surface_start)
surface = screen[surface_start:surface_end]
assert "uiView.setNeedsLayout()" not in surface
assert "updateAttachedSampleBufferLayerFrameIfNeeded()" in screen
frame_start = screen.index("private func updateAttachedSampleBufferLayerFrameIfNeeded")
frame_end = screen.index("private func reportPresentationStateIfChanged", frame_start)
frame_method = screen[frame_start:frame_end]
assert "CATransaction.setDisableActions(true)" in frame_method
assert "CATransaction.setCompletionBlock" in frame_method

advance = danmaku[danmaku.index("private func advance(to mediaTime: Double)"):danmaku.index("private func addLayer(for flight: Flight, mediaTime: Double)")]
assert "position =" not in advance and "update(" not in advance
print("ProMotion render-server danmaku animation checks passed.")
PY


# The SampleBuffer layer frame is only committed on an actual bounds change.
python3 - <<'PY'
from pathlib import Path
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
surface_start = screen.index("private struct PlayerLayerSurface")
surface_end = screen.index("private struct DanmakuRenderItem", surface_start)
surface = screen[surface_start:surface_end]
assert "uiView.setNeedsLayout()" not in surface
assert "pictureInPicture.attach(to: uiView.playerLayer)" in surface
view_start = screen.index("private final class PlayerLayerView")
view_end = screen.index("private struct PlayerLayerSurface", view_start)
view = screen[view_start:view_end]
assert "sampleBufferLayer.frame != bounds || !layoutTransactionCommitted" in view
assert "CATransaction.setDisableActions(true)" in view
assert "updateAttachedSampleBufferLayerFrameIfNeeded()" in view
print("PlayerLayerSurface no-op layout and transaction-safe frame checks passed.")
PY


# Regression guards for the explicit custom-engine resume, watchdog phases and
# the deployment-compatible committed-frame/danmaku gate.
python3 - <<'PY'
from pathlib import Path

screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
video = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxMP4PlaybackPipeline.swift").read_text()
audio = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4AACAudioPlaybackPipeline.swift").read_text()
engine = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackEngine.swift").read_text()
tests = Path("BeixiaoguoCore/Tests/BeixiaoguoPlaybackCoreTests/PlaybackSchedulingTests.swift").read_text()

view_start = screen.index("private final class PlayerLayerView")
view_end = screen.index("private struct PlayerLayerSurface", view_start)
view = screen[view_start:view_end]
assert "hasEnqueuedFirstFrameProvider()" in view
assert "markFirstFrameCommitted()" in manager
assert "hasCommittedFirstFrame" in engine
assert "if !watchdogStartupValidated && firstFrameCommitted && audioReady" in engine
assert "firstFrameCommitted: firstFrameCommitted" in engine
assert "sampleBufferLayer.status == .rendering" in view
assert "sampleBufferLayer.error != nil" in view
assert "viewAttached: window != nil" in view
assert "layoutTransactionCommitted: layoutTransactionCommitted" in view
assert "CATransaction.setCompletionBlock" in view
assert "didReportSampleBufferReady" in view
assert "CADisplayLink is an auxiliary re-evaluation event" in view
assert "physical display scan-out" in view
assert "sampleBufferLayer.isReadyForDisplay" not in view
assert "playerLayer.observe(\\.isReadyForDisplay" in view
assert "self.usesAVPlayer" in view and "self.attachedSampleBufferLayer == nil" in view and "self.matchesPresentationIdentity(" in view and "observedPresentationGeneration" in view

surface_start = screen.index("private struct PlayerLayerSurface")
surface_end = screen.index("private struct DanmakuRenderItem", surface_start)
surface = screen[surface_start:surface_end]
assert surface.count("presentationSize: sampleBufferPresentationSize") == 2
assert "sessionID: sessionID" in surface and "episodeID: episodeID" in surface
assert "onPresentationStateChange: onPresentationStateChange" in surface
assert "hasEnqueuedFirstFrame: hasEnqueuedFirstFrame" in surface
assert "view.playerLayer.player = usesAVPlayer ? player : nil" in surface
assert "let desiredPlayer: AVPlayer? = usesAVPlayer ? player : nil" in surface
assert "presentationSize: nil" in surface

assert "PlaybackClockResumePolicy.shouldResume(" in engine
resume_policy = engine[engine.index("private func startPlaybackClockIfReadyLocked"):engine.index("private func startWatchdog")]
assert "requestedRate: requestedRate" in resume_policy
assert "synchronizerRate: playbackClock.rate" in resume_policy
assert "try video.resume()" in resume_policy
assert "!video.isClockStarted" not in resume_policy
assert "startPlaybackClockIfReadyLocked(currentVideo)" in engine

assert "PlaybackStartupWatchdogPolicy.shouldFailStartup(" in engine
assert "PlaybackStallWatchdogPolicy.shouldFailStalledPlayback(" in engine
assert "WATCHDOG_STARTUP_PASSED" in engine
assert "WATCHDOG_STALL_DETECTED" in engine
assert "WATCHDOG_SUSPENDED_USER_PAUSE" in engine
assert "WATCHDOG_SUSPENDED_SEEK" in engine
assert "CUSTOM_ENGINE_FALLBACK" in engine
assert "cancelWatchdogLocked()" in engine
assert "isWaitingForData" in engine
assert "endOfStreamGate.didEmit" in engine
assert "controlGeneration" in engine
assert "playbackClockStallErrorIfNeeded" not in engine

assert "isWaitingForSourceData" in video
assert "isWaitingForSourceData" in audio
assert "PLAYBACK_USER_PAUSE" in manager
assert "PLAYBACK_USER_RESUME" in manager
assert "PLAYBACK_RESUME_RESULT" in manager
assert "PLAYBACK_RATE_CHANGE_RESULT" in manager
assert "lastDanmakuBoundClockID" in manager
assert "lastDanmakuRendererBindingState" in manager
assert "DANMAKU_CLOCK_BIND" in manager and "DANMAKU_CLOCK_UNBIND" in manager
assert "danmakuClockMatchesPlayback" in manager
assert "danmakuClockTime=UNKNOWN(view-private-clock)" in manager
assert "danmakuClockBindingState=" in manager
assert "reportDanmakuClockUnbinding" in screen
assert "private var sourceClock: PlaybackMediaClock?" in screen
assert "private weak var sourceClock" not in screen
assert "DANMAKU_RENDER_EMIT" in screen and "reportDanmakuRenderEvent" in manager
assert "routeReason = .customEngineStartupFailed" in manager
assert "routeReason = .customEnginePlaybackStalled" in manager

assert "DanmakuOverlayGatePolicy.evaluate" in screen
assert "firstFrameCommitted: player.firstFrameCommitted" in screen
assert "layoutCommitted: player.videoPresentationLayoutCommitted" in screen
assert "presentationSessionID" in screen and "presentationGeneration" in screen
assert "player.presentationEngineID == player.activePlaybackEngineID" in screen
assert "player.presentationIdentityMatchesCurrentPlayback" in screen
assert "frameDeadline" not in screen
move_start = screen.index("private func moveEpisode(")
move_end = screen.index("private func ", move_start + 20)
transition = screen[move_start:move_end]
assert "transition-timeout-no-fail-open" in transition
assert "transitionWaitToken" in screen and "cancelTransitionWaitTask()" in screen
assert "DanmakuTransitionWaitIdentity" in transition
assert "identity.matches(" in transition
assert "identity.isPendingBeforeFirstFrame(" in transition
assert 'evaluateDanmakuOverlayGate(trigger: "transition-timeout-no-fail-open")' not in transition
error_start = transition.index("if player.errorMessage != nil")
assert "waitingForCommittedFrame = false" not in transition[transition.index("transition-timeout-no-fail-open"):], "Timeout must not fail-open the Gate."
assert "waitingForCommittedFrame = false" in transition[error_start:], "An actual load error may clear the transition cover."
clear_start = screen.index("private func clearCommittedIncomingFrameIfReady()")
clear_end = screen.index("private func moveEpisode(", clear_start)
clear = screen[clear_start:clear_end]
assert "player.firstFrameCommitted" in clear
assert "player.videoPresentationLayoutCommitted" in clear
assert "player.playbackIsActivelyPlaying" not in clear

assert "func testPreviouslyStartedClockMustResumeWhenSynchronizerRateIsZero" in tests
assert "for rate: Float in [1, 2, 3, 5]" in tests
assert "ten-second user pause" in tests
assert "func testFirstFrameCommitRequiresEnqueueRenderingHealthyAttachedBoundsAndLayoutCommit" in tests
assert "func testDanmakuGatePreservesCommitDuringLoadingButDoesNotOpenUntilLoadingEnds" in tests
wait_tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()
assert "func testMatchingTransitionWaitIsValidOnlyBeforeFirstFrameCommit" in wait_tests
assert "func testLateTimeoutFromOldTokenSessionEpisodeOrGenerationIsRejected" in wait_tests
assert "func testFiveXStartupAdmitsOpeningCommentsInsteadOfSkippingThem" in wait_tests
assert "func testRetentionCursorDoesNotSkipAnyCommentThatCouldStillBeAlive" in wait_tests
print("Custom-engine resume, split watchdog, committed first-frame and danmaku transition/clock regression checks passed.")
PY


# P0 regression guards: custom-engine geometry must not depend on UIKit @State delivery,
# and every UIKit -> SwiftUI callback must be deferred and presentation-identity checked.
python3 - <<'PY'
from pathlib import Path

screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()

assert "private func aspectFitVideoRect(in boundsSize: CGSize, presentationSize: CGSize?) -> CGRect" in screen
area_start = screen.index("private func videoArea(")
area_end = screen.index("\n    private func ", area_start + 1)
area = screen[area_start:area_end]
custom_branch = area[area.index("if usesAVPlayerPresentation {"):area.index("let portraitDanmakuCanSitAboveVideo")]
assert "effectiveVideoRect = playerVideoRect" in custom_branch.split("} else {", 1)[0]
assert "effectiveVideoRect = aspectFitVideoRect(" in custom_branch.split("} else {", 1)[1]
assert "playerVideoRect" not in custom_branch.split("} else {", 1)[1], "Custom engine geometry must never fall back to a stale AVPlayer rect."

overlay_start = area.index("if danmakuOverlayGateIsOpen &&")
overlay_end = area.index("Color.clear", overlay_start)
danmaku_placement = area[overlay_start:overlay_end]
assert "effectiveVideoRect.width > 1 && effectiveVideoRect.height > 1" in danmaku_placement
assert "effectiveVideoRect" in danmaku_placement
assert "playerVideoRect" not in danmaku_placement, "All renderer dimensions and placement must use effectiveVideoRect."

view_start = screen.index("private final class PlayerLayerView")
view_end = screen.index("private struct PlayerLayerSurface", view_start)
view = screen[view_start:view_end]
identity_start = view.index("let identityChanged")
identity_end = view.index("if attachedSampleBufferLayer !== sampleBufferLayer", identity_start)
identity_switch = view[identity_start:identity_end]
assert "lastReportedVideoRect = .null" in identity_switch, "Rect dedup cache must reset on presentation identity change."
assert "presentationGeneration" in identity_switch
for helper in ("emitVideoRectChange", "emitPresentationStateChange", "emitReadyForDisplay"):
    start = view.index("private func " + helper)
    end = view.index("\n    }", start) + 6
    assert "DispatchQueue.main.async" in view[start:end], f"{helper} must defer callback delivery."
    assert "matchesPresentationIdentity" in view[start:end], f"{helper} must reject stale presentation callbacks."
assert "emitVideoRectChange(rect)" in view
assert "emitPresentationStateChange(" in view
assert "emitReadyForDisplay(true)" in view
assert "observedPresentationGeneration" in view, "AVPlayer KVO readiness must capture presentation identity."

ready_start = area.index("onReadyForDisplay: { ready in")
ready_end = area.index("onVideoRectChange: { rect in", ready_start)
ready_callback = area[ready_start:ready_end]
identity_guard = ready_callback.index("guard player.isCurrentPlaybackPresentation(")
assert identity_guard < ready_callback.index("isVideoFrameReady = true"), "Ready state mutation must remain behind the current presentation identity guard."
assert identity_guard < ready_callback.index("clearCommittedIncomingFrameIfReady()"), "Transition completion must remain behind the current presentation identity guard."

rect_start = area.index("onVideoRectChange: { rect in")
rect_end = area.index("\n                }", rect_start)
rect_callback = area[rect_start:rect_end]
rect_identity_guard = rect_callback.index("guard player.isCurrentPlaybackPresentation(")
assert rect_identity_guard < rect_callback.index("playerVideoRect = rect"), "The AVPlayer rect @State write must remain behind the presentation identity guard."

surface_start = screen.index("private struct PlayerLayerSurface")
surface_end = screen.index("private struct DanmakuRenderItem", surface_start)
surface = screen[surface_start:surface_end]
assert "let presentationGeneration: Int" in surface
assert surface.count("presentationGeneration: presentationGeneration") == 2
assert "presentationGeneration: -1" in surface

overlay_start = screen.index("private struct DanmakuOverlay: UIViewRepresentable")
overlay_end = screen.index("private final class DanmakuDisplayLinkProxy", overlay_start)
overlay = screen[overlay_start:overlay_end]
assert "private static func identityIsCurrent(" in overlay
assert "DispatchQueue.main.async" in overlay
assert "reportClockBindingAsync" in overlay
assert "reportRendererMountedAsync" in overlay
assert "DANMAKU_RENDERER_MOUNTED" in overlay
assert "DANMAKU_RENDERER_DISMOUNTED" in overlay
assert "player.reportDanmakuClockBinding(" in overlay
assert "player.reportDanmakuClockUnbinding(" in overlay
assert "identityCurrent=\\(current)" in overlay

assert 'public private(set) var danmakuRenderDiagnostic = "not-mounted"' in manager
assert 'public private(set) var danmakuOverlayGateDiagnostic = "not-evaluated"' in manager
assert '@Published public private(set) var danmakuRenderDiagnostic' not in manager
assert '@Published public private(set) var danmakuOverlayGateDiagnostic' not in manager
assert "public func isCurrentPlaybackPresentation(" in manager
assert "presentationGeneration expectedPresentationGeneration: Int" in manager
assert "engineID: String," in manager[manager.index("public func reportDanmakuClockBinding"):manager.index("public func reportDanmakuClockUnbinding")]
print("Danmaku P0 rect-delivery, renderer lifecycle and stale-identity regression checks passed.")
PY


# W1-W6 stability regression gates. These are additive; all older assertions above stay intact.
python3 - <<'PY'
from pathlib import Path

manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
loader = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/StreamLoader.swift").read_text()
root = Path("Beixiaoguo/RootView.swift").read_text()
app = Path("Beixiaoguo/BeixiaoguoApp.swift").read_text()
app_model = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()
store = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/LibraryStore.swift").read_text()
schedule = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackScheduling.swift").read_text()
engine = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackEngine.swift").read_text()
pipeline = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxMP4PlaybackPipeline.swift").read_text()
decoder = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxDecoder.swift").read_text()
window_cache = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4ByteSourceWindowCache.swift").read_text()
renderer = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/SampleBufferRenderer.swift").read_text()
demuxer = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4SampleTableDemuxer.swift").read_text()
cenc = Path("BeixiaoguoCore/Sources/CENC/CENC.swift").read_text()
search = Path("Beixiaoguo/Views/SearchView.swift").read_text()
discover = Path("Beixiaoguo/Views/DiscoverView.swift").read_text()
ranking = Path("Beixiaoguo/Views/RankingView.swift").read_text()
new_releases = Path("Beixiaoguo/Views/NewReleasesView.swift").read_text()
mine = Path("Beixiaoguo/Views/MineView.swift").read_text()
quality = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/Support.swift").read_text()
workflow = Path(".github/workflows/ios.yml").read_text()

assert "private func restartPrewarmIfNeeded()" in manager
assert 'prewarmStatus.contains("等待")' not in manager and 'prewarmStatus.contains("暂缓")' not in manager
assert "MEMORY_WARNING" in manager and "releaseAllPrefetches(clearActive: false)" in manager
assert "private var prepareTask: Task<Void, Never>?" in loader
assert "prepareTask?.cancel()" in loader
assert "timeoutIntervalForResource = 40" in loader
assert "recordRangeRequest(requestedOffset: offset, currentOffset: offset, end: end)" in loader
assert "sink is LoadingSink || sink is MemoryRangeReadSink" in loader
assert "t.request is LoadingSink || t.request is MemoryRangeReadSink" in loader
assert "self.sources[sourceIndex]" in loader and "let attempts = max(1, min(3, self.sources.count + 1))" in loader
assert ".onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification))" not in root
assert "case .background:" in app and "model.flushPersistence()" in app
assert "applicationDidEnterBackground()" in app and "applicationWillEnterForeground()" in app
assert "isCustomSampleBufferPiPStarting" in manager
assert "prepareCustomSampleBufferPiPSessionIfNeeded()" in manager
assert "SampleBuffer PiP content source prebuilt; manual start remains user-triggered" in manager
assert "SAMPLE_BUFFER_PIP_DISPLAY_FAILURE keepingCustomEngine=true" in manager
assert "private var writeQueue = DispatchQueue" in store or "private let writeQueue = DispatchQueue" in store
assert "func flush()" in store
assert "public private(set) var diagnostics: [String]" in app_model
assert "@Published public private(set) var diagnostics" not in app_model
assert "diagnosticsFlushTask" in app_model and "danmakuGateTimingRing" in app_model
assert "DANMAKU_GATE_EVALUATE" in app_model and "storage.flush()" in app_model
assert "requestID == requestID" in app_model or "self.rankingRequestID == requestID" in app_model
assert "self.newReleasesRequestID == requestID" in app_model
assert "playbackRate: Double = 1.0" in schedule
assert "validRate / Double(effectiveRefreshRate)" in schedule
player_screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
assert "link.targetTimestamp - link.timestamp" in player_screen
assert "onDisplayTick: { player.displayTick(refreshRate: $0) }" in player_screen
assert "PlaybackBufferingWatchdogPolicy" in schedule
assert "WATCHDOG_BUFFERING_TIMEOUT" in engine and "bufferingWatchdogTimeout" in engine
assert "private func drainLatestSeekRequests()" in engine
assert "pendingSeekRequest" in engine and "maximumQueuedFrames: oldVideo.maximumQueuedFrames" in engine
assert "infoFlags.contains(.frameDropped)" in decoder and "VT_FRAME_DROPPED" in decoder
assert "decoderLifecycleQueue.async" in pipeline and "await task?.value" in pipeline
assert "withTaskCancellationHandler" in window_cache
assert "flight.token == token" in window_cache and "flight.task.cancel()" in window_cache
assert "private var automaticAudioFlushHandler" in renderer
assert "audioSerializationQueue.sync { automaticAudioFlushHandler }" in renderer
assert "box.end - box.payloadStart >= 8" in demuxer
assert "mediaEdit.segmentDuration == 0" in demuxer and "mediaEnd = nil" in demuxer
assert "moov exceeds the 64 MiB parser budget" in cenc
assert "sample count exceeds 500,000" in cenc
assert "invalid or truncated stsc entries" in cenc
assert "subsample range exceeds sample boundary" in cenc
assert "searchGeneration" in search and "footerVisible" in search
assert "PaginationFooter(" in search and ".onChange(of: loading)" in search
assert "errorMessage == nil" in search
assert "LazyVStack(alignment: .leading, spacing: 16)" not in search
for name, view, loading_name in [
    ("discover", discover, "model.isLoadingHome"),
    ("ranking", ranking, "model.isLoadingRanking"),
    ("new releases", new_releases, "model.isLoadingNewReleases"),
]:
    assert "return index == max(total - 4, 0)" in view, f"{name} prefetch threshold changed"
    assert "footerVisible" in view and ".onAppear {" in view and ".onChange(of: " + loading_name + ")" in view, f"{name} footer does not retry when loading state changes"
    assert "triggerNextPageIfNeeded" in view, f"{name} missing footer visibility latch"
assert mine.count("LazyHStack(alignment: .top, spacing: 10)") >= 2
assert "streamQualityScore(definition:" in quality
assert "beixiaoguo-ios15-${{ github.workflow }}-${{ github.ref }}" in workflow
print("W1-W6 prewarm, lifecycle, PiP, cancellation, watchdog, CENC, diagnostics, search-pagination and CI regression gates passed.")
PY

 
# v1.0.58 audit closeout guards: dropped VT frames, tri-state seeks,
# retained teardown, cross-series serialization, and omitted W1/W6 checks.
python3 - <<'PY'
from pathlib import Path

manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
decoder = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxDecoder.swift").read_text()
pipeline = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/VideoToolboxMP4PlaybackPipeline.swift").read_text()
engine = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/PlaybackEngine.swift").read_text()
window_cache = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4ByteSourceWindowCache.swift").read_text()
demuxer = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4SampleTableDemuxer.swift").read_text()
new_releases = Path("Beixiaoguo/Views/NewReleasesView.swift").read_text()
tv_handoff = Path("Beixiaoguo/Views/TVHandoffView.swift").read_text()
search = Path("Beixiaoguo/Views/SearchView.swift").read_text()
about = Path("Beixiaoguo/Views/AboutView.swift").read_text()
core_tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()
pipeline_tests = Path("BeixiaoguoCore/Tests/BeixiaoguoPlaybackCoreTests/VideoToolboxMP4PlaybackPipelineTests.swift").read_text()
seek_tests = Path("BeixiaoguoCore/Tests/BeixiaoguoPlaybackCoreTests/PlaybackEngineContractTests.swift").read_text()

# VT frameDropped must notify the pipeline, remove its pending sample, and
# return both permits. Logging alone is not a completion.
assert "onFrameDropped" in decoder and "dropped?(presentationTime, infoFlags, callbackGeneration)" in decoder
assert "receiveDroppedDecoderFrame" in pipeline
drop_handler = pipeline[pipeline.index("private func receiveDroppedDecoderFrame"):pipeline.index("private func receiveDecoderOutput")]
assert "removePendingSample" in drop_handler
assert "VideoToolboxDroppedFrameAccounting.releasePermits" in drop_handler
assert "framePermitGate: decoderGate" in drop_handler and "outputFrameSlotGate: outputGate" in drop_handler
assert "await framePermitGate.release()" in pipeline and "await outputFrameSlotGate.release()" in pipeline

# Both normal stop and failure must retain the same teardown task, and
# stopAndWait must await that retained task.
assert "private func beginTeardownLocked() -> Task<Void, Never>" in pipeline
stop_start = pipeline.index("public func stop()")
stop_end = pipeline.index("public func stopAndWait()", stop_start)
assert "beginTeardownLocked()" in pipeline[stop_start:stop_end]
wait_start = pipeline.index("public func stopAndWait()")
wait_end = pipeline.index("private func submitSamplesInDecodeOrder", wait_start)
assert "let task = teardownTask" in pipeline[wait_start:wait_end]
assert "VideoToolboxPipelineTeardown.wait(for: task)" in pipeline[wait_start:wait_end]
fail_start = pipeline.index("private func fail(_ error: Error)")
assert "beginTeardownLocked()" in pipeline[fail_start:]
assert "decoderLifecycleQueue.async" not in pipeline[fail_start:], "Failure teardown must not detach an unretained invalidation task."

# latest-wins replacement is not a failure; only .failed may fall back.
assert "public enum CustomMP4SeekOutcome" in engine
assert "case superseded" in engine and "seekWithOutcome(to time: CMTime)" in engine
assert "superseded?.continuation.resume(returning: .superseded)" in engine
assert "CustomMP4SeekOutcome.resolve(" in engine
assert "continuation.resume(returning: false)" not in engine
seek_manager = manager[manager.index("public func seekAndWait(to seconds: Double)"):manager.index("public func startCustomSampleBufferPiP()", manager.index("public func seekAndWait(to seconds: Double)"))]
assert "case .superseded:" in seek_manager and "return false" in seek_manager
assert seek_manager.index("case .failed:") < seek_manager.index("fallbackToAVPlayer(")
assert "seekRequestID" in manager and "self.seekRequestID == requestID" in manager
assert "shouldReevaluateClock" in engine and "pendingSeekRequest == nil" in engine

# Dismiss teardown is retained and awaited before another series starts.
assert "pendingDismissTeardownTask" in manager
assert "await awaitPendingDismissTeardown()" in manager
assert "await outgoingEngine?.stopAndWait()" in manager
assert "await previousTeardown?.value" in manager

# PiP state resets on fallback and detach; its independent 16 ms pump is
# explicitly accounted as a 60 Hz display tick.
assert manager.count("isCustomSampleBufferPiPStarting = false") >= 2
assert "displayTick(refreshRate: 60)" in manager

# Warm-cache diagnostics, memory-pressure telemetry, and date formatter reuse.
for field in ("prewarmStatus=", "prewarmEnabled=", "mediaPrefetchEnabled=", "effectiveRamBudgetMiB=", "prewarmedBytes=", "retainedEpisodes=", "prewarmEpisodes="):
    assert field in manager
assert "PREWARM schedule" in manager and "PREWARM finished" in manager and "MEMORY_WARNING" in manager
assert "private let telemetryDateFormatter = ISO8601DateFormatter()" in manager
assert "telemetryDateFormatter.string(from: Date())" in manager
assert "ISO8601DateFormatter().string(from: Date())" not in manager
assert "PlaybackPrewarmPolicy.shouldRestart(" in manager
assert "PlaybackPrewarmPolicy.upcomingEvictionOrder(firstWanted..<endWanted)" in manager

# Small omissions and UI correctness.
assert 'Locale(identifier: "zh_CN")' in new_releases
assert new_releases.count("DateFormatter()") == 3
assert "if sendingID == nil { onDismiss() }" not in tv_handoff
assert tv_handoff.count("Button { onDismiss() } label: {") >= 2
assert "if loading && results.isEmpty" in search
assert 'infoRow("Content SDK", "openhongguo 1.1.3")' in about
assert "children(of: edts, bytes: b)" in demuxer
load_block_start = window_cache.index("private func loadBlock(")
load_block_end = window_cache.index("\n    }", load_block_start) + 6
assert "try Task.checkCancellation()" in window_cache[load_block_start:load_block_end]

# Required regression tests for the audited behaviors and previously missing items.
for name in (
    "testStreamQualityScoreNormalizesDefinitionLabelsAndPrioritizesActualDimensions",
    "testPrewarmRestartHonoursBackgroundPiPAndUpcomingEvictionOrder",
    "testPlaybackDiagnosticSnapshotIncludesPrewarmAndMemoryWarningTelemetry",
    "testPreloadRetriesChunkOnBackupMirrorAfterPrimaryRangeFailure",
    "testInvalidateCancelsInFlightPrepareTaskAndResolvesByteCountWaiter",
    "testFollowUpSeasonTitlesNormalizeAndRejectDifferentShows",
    "testFollowUpSnapshotRoundTripsSubscriptionsAndNoticeDeduplication",
):
    assert f"func {name}" in core_tests, f"Missing CoreTests regression: {name}"
assert "STREAM_RANGE" in core_tests
follow_ups = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/FollowUps.swift").read_text()
follow_up_model = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()
follow_up_detail = Path("Beixiaoguo/Views/SeriesDetailView.swift").read_text()
follow_up_mine = Path("Beixiaoguo/Views/MineView.swift").read_text()
follow_up_root = Path("Beixiaoguo/RootView.swift").read_text()
assert "func scanFollowUps(force: Bool = false)" in follow_up_model
assert "scanFollowUpReleaseCalendar(client: client)" in follow_up_model
assert 'name: "follow-ups.json"' in follow_up_model
assert "followUpSeasonNumber" in follow_ups and "followUpSameSeriesTitle" in follow_ups
assert "model.isFollowing(series.id)" in follow_up_detail and "model.addFollowUp(for: series, album: album)" in follow_up_detail
assert 'followUpHeader(count: model.followUps.count)' in follow_up_mine
assert "!player.isPresented" in follow_up_model and "activeFollowUpNotice == nil" in follow_up_model
assert "model.presentPendingFollowUpNoticeIfNeeded()" in follow_up_root
assert "15 * 60 * 1_000_000_000" in follow_up_root
assert ".alert(item: Binding<FollowUpNotice?>(" in follow_up_root
assert "UNUserNotificationCenter" not in follow_up_root, "Follow-up alerts must remain in-app only."
assert "func testDroppedVTFrameRetiresPendingSampleAndReleasesBothPermitGates" in pipeline_tests
assert "func testStopAndWaitWaitsUntilTheRetainedTeardownTaskFinishes" in pipeline_tests
assert "func testCustomMP4SeekOutcomeDistinguishesSupersededFromEngineFailure" in seek_tests
print("v1.0.58 VT drop, latest-wins seek, teardown, cross-series, PiP, telemetry, omission and regression-test gates passed.")
PY


# Handoff P0/P1 and parser-cancellation regression guards.
python3 - <<'PY'
import re
from pathlib import Path

tv_manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/TVHandoffManager.swift").read_text()
receiver = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PhoneHandoffReceiver.swift").read_text()
root = Path("Beixiaoguo/RootView.swift").read_text()
tv_view = Path("Beixiaoguo/Views/TVHandoffView.swift").read_text()
app_model = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()
demuxer = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4SampleTableDemuxer.swift").read_text()
stream_loader = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/StreamLoader.swift").read_text()

assert ".bonjourWithTXTRecord(" in tv_manager, "Bonjour browsing must include TXT metadata."
assert not re.search(r"NWBrowser\s*\(\s*for:\s*\.bonjour\s*\(", tv_manager), "Do not regress to the Bonjour descriptor that omits TXT metadata."
assert '"_hongguotv._tcp."' not in tv_manager and '"_kaixinguo-handoff._tcp."' not in tv_manager, "Service types must match Info.plist without trailing dots."
assert "case .data(let data):" in tv_manager and "caseInsensitiveCompare(key)" in tv_manager, "TXT parsing must handle data entries and case-insensitive keys."
assert "previousByService[item.serviceName]" in tv_manager, "Bonjour refreshes must preserve previously hydrated identity metadata."
assert tv_manager.count("params.includePeerToPeer = false") >= 2 and "transferParams.includePeerToPeer = false" in tv_manager, "Disable peer-to-peer interfaces for discovery, probes, and transfers."
assert "timeout: 3.5" in tv_manager and "waitingErrorDescription = error.localizedDescription" in tv_manager, "Device probes need a bounded timeout with network-wait details."
assert "ipOptions.version = .v4" in receiver, "The receiving listener must use IPv4 for cross-platform discovery."
assert "params.includePeerToPeer = false" in receiver and "params.allowLocalEndpointReuse = true" in receiver, "Disable AWDL and configure listener endpoint reuse."
assert "serviceRegistrationUpdateHandler" in receiver and "statusSummary" in receiver, "Bonjour registration and listener state must be visible."
assert "scenePhase != .background && handoffStore.receiveEnabled" in root, "Transient inactive scenes must not stop the receiver."
assert "handoffReceiverStatus" in app_model and "@Published public var handoffReceiverStatus" not in app_model, "Receiver status must not publish a global AppModel redraw."
handoff_store = Path("Beixiaoguo/HandoffStore.swift").read_text()
settings = Path("Beixiaoguo/Views/SettingsView.swift").read_text()
assert "HANDOFF_TOGGLE_SET" in receiver and "params.requiredInterfaceType = .wifi" in receiver, "Handoff toggles and listener must be Wi-Fi-bound."
assert "NWPathMonitor(requiredInterfaceType: .wifi)" in receiver and "retryDelaySeconds = [1, 3, 8]" in receiver, "Wi-Fi path recovery and bounded backoff are required."
assert 'monitor.pathUpdateHandler = { [weak self, weak monitor] path in' in receiver, "Wi-Fi path callbacks must retain weak monitor identity."
assert "guard let self, let monitor, self.wifiPathMonitor === monitor else { return }" in receiver, "Delayed path tasks from retired monitors must be ignored."
assert 'newListener.newConnectionHandler = { [weak self, weak newListener] connection in' in receiver, "Inbound connections must retain weak listener identity."
assert "guard let self, let newListener, self.listener === newListener, self.shouldRun else {" in receiver, "Connections from retired listeners must be rejected."
assert "guard wifiSatisfied, shouldRun else { return }" in receiver and "registrationGraceSeconds" in receiver and "exhaustedCooldownSeconds" in receiver and "isListenerWaiting" in receiver, "Wi-Fi path recovery must heal stalled listeners without thrashing startup, waiting, or retry backoff."
assert "guard hadWork else { return }" in receiver and "guard statusSummary != oldValue else { return }" in receiver, "Receiver must suppress duplicate status updates and idle stop events."
assert "if model.lastError != nil" in root, "Clearing handoff errors must not trigger redundant AppModel redraws."
assert 'appendDiagnostic("HANDOFF_EVENT' not in app_model, "Handoff event persistence must not duplicate diagnostic-center events."
assert "case .remove(let endpoint):" in receiver and "registration_removed" in receiver, "Bonjour removal must recreate the listener."
assert "HandoffStatusRow(receiver: handoffStore.receiver)" in settings and "if handoffStore.receiveEnabled {" not in settings, "Settings form must keep a fixed handoff row structure."
assert 'Text("应用在前台时，开启后附近设备可以将剧集、集数和进度接力到本机；关闭时停止广播。媒体地址和解密密钥不会通过接力协议传输。若开启 LocalDevVPN，请先关闭 VPN 再互搜。")' in settings, "Handoff explanation must not change on toggle."
assert "UserDefaults.standard.set(enabled, forKey: Self.receiveEnabledKey)" in handoff_store and "handoff-events.json" in app_model, "Handoff setting and critical events must persist."
send_body = tv_view[tv_view.index("private func send(to device:"):tv_view.index("private func clampedHandoffPosition(")]
assert send_body.index("manager.send(") < send_body.index("manager.stopDiscovery()"), "Do not stop discovery before a handoff send succeeds."
assert "too many top-level boxes" in demuxer and "guard boxesVisited <= 100_000" in demuxer, "Top-level MP4 box scanning must be bounded."
assert "if error is CancellationError { break }" in stream_loader, "Cancellation must stop source failover immediately."
print("Handoff TXT discovery, IPv4 listener, live registration status, retry/refresh lifecycle, MP4 box ceiling, and cancellation guards passed.")
PY


# BEIXIAOGUO_DIAG_V1 integration/regression gates.
python3 - <<'PY'
from pathlib import Path
center_path = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/DiagnosticCenter.swift")
view_path = Path("Beixiaoguo/Views/DiagnosticsConfigView.swift")
view = Path("Beixiaoguo/Views/TVHandoffView.swift").read_text()
center = center_path.read_text()
app = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/AppModel.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
tv = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/TVHandoffManager.swift").read_text()
receiver = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PhoneHandoffReceiver.swift").read_text()
root = Path("Beixiaoguo/RootView.swift").read_text()
screen = Path("Beixiaoguo/Views/PlayerScreen.swift").read_text()
settings = Path("Beixiaoguo/Views/SettingsView.swift").read_text()
tests = Path("BeixiaoguoCore/Tests/BeixiaoguoCoreTests/CoreTests.swift").read_text()
assert center_path.exists() and view_path.exists()
for domain in ("playback", "decode", "network", "cache", "handoff", "danmaku", "feed"):
    assert f"case {domain}" in center
assert "case compact" in center and "case detailed" in center
assert "HANDOFF_BROWSE_START" in tv and "HANDOFF_BROWSE_ITEM" in tv
assert "HANDOFF_HYDRATE_OK" in tv and "HANDOFF_HYDRATE_FAIL" in tv
assert "HANDOFF_SEND_CONN_WAITING" in tv and "HANDOFF_SEND_CONN_READY" in tv
assert "HANDOFF_SEND_CONN_FAILED" in tv and "HANDOFF_SEND_ACK" in tv
assert "HANDOFF_RX_REG" in receiver and "HANDOFF_RX_CONN" in receiver
assert "HANDOFF_RX_MSG" in receiver and "HANDOFF_RX_ACK" in receiver
assert "handoffReceiver.onDiagnostic" in root and "manager.onDiagnostic" in view
assert ".environmentObject(model)" in screen
assert "model.diagnosticReport(fallbackPlaybackReport: player.completePlaybackDiagnosticReport)" in screen
assert "DiagnosticsConfigView(center: model.diagnosticCenter)" in settings
assert "onTelemetry?(event)" in manager and "player.onTelemetry" in app
assert "clearDiagnosticLogs()" in app and "clearPlaybackTelemetry()" in manager
for name in (
    "testDiagnosticCenterKeepsIndependentBoundedDomainRings",
    "testDiagnosticCompactFilteringAndDetailedRepeatedEventFolding",
    "testDiagnosticReportPreservesUsefulURLAndTXTFieldsWithoutGlobalMasking",
    "testDiagnosticConfigRoundTripsAndPresetsMatch",
):
    assert name in tests
for filename in ("DiscoverView.swift", "RankingView.swift", "NewReleasesView.swift"):
    assert "!model.player.isPresented" in (Path("Beixiaoguo/Views") / filename).read_text(), filename
print("BEIXIAOGUO_DIAG_V1 configuration, export, telemetry, handoff and feed-cover regression gates passed.")
PY

# v1.0.81 audit regression gates: viewport-based pagination, renderer recovery,
# seek fallback correctness, bounded telemetry, live diagnostic snapshots and parser copies.
python3 - <<'PY'
from pathlib import Path

views = Path("Beixiaoguo/Views")
components = (views / "Components.swift").read_text()
screen = (views / "PlayerScreen.swift").read_text()
manager = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/PlayerManager.swift").read_text()
loader = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/StreamLoader.swift").read_text()
settings = (views / "SettingsView.swift").read_text()
diagnostics = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/DiagnosticCenter.swift").read_text()
handoff = Path("BeixiaoguoCore/Sources/BeixiaoguoCore/TVHandoffManager.swift").read_text()
demuxer = Path("BeixiaoguoCore/Sources/BeixiaoguoPlaybackCore/MP4SampleTableDemuxer.swift").read_text()

assert "func trackFooterVisibility(" in components
for filename in ("DiscoverView.swift", "RankingView.swift", "NewReleasesView.swift", "SearchView.swift"):
    text = (views / filename).read_text()
    assert ".trackFooterVisibility(" in text, f"{filename} must use viewport-based footer visibility"
    assert "!model.player.isPresented" in text, f"{filename} must block pagination while player is presented"
    footer_start = text.index("PaginationFooter(")
    footer_end = text.index(".onDisappear { footerVisible = false }", footer_start)
    footer = text[footer_start:footer_end]
    assert "footerVisible = true" not in footer, f"{filename} must not blindly latch footerVisible in VStack onAppear"

tick_start = screen.index("func displayRefreshTick(")
tick_end = screen.index("private func startDisplayLink()", tick_start)
tick = screen[tick_start:tick_end]
assert "sampleBufferLayer.status == .failed" not in tick, "displayRefreshTick must defer failure to PlayerManager recovery"
assert "player.currentSeekThumbnailAsset" in screen
assert "public var currentSeekThumbnailAsset: AVAsset?" in manager
seek_start = manager.index("public func seekAndWait(to seconds: Double)")
seek_end = manager.index("public func startCustomSampleBufferPiP()", seek_start)
seek = manager[seek_start:seek_end]
assert "requestGeneration == generation" in seek
assert "fallbackToAVPlayer(" in seek and "Do not perform a second AVPlayer seek" in seek
recovery_start = manager.index("private func recoverCustomRendererAfterFailure(")
recovery_end = manager.index("@discardableResult\n    public func displayTick", recovery_start)
recovery = manager[recovery_start:recovery_end]
assert "customRendererRecoveryCount > 2" in recovery and "isRecoveringCustomRenderer = true" in recovery
assert "rendererNeedsRecovery" in manager and "resumeOverride:" in recovery
assert "suppressRepeatedIdle" in loader and "lastRangeWindowWasIdle" in loader
assert "DiagnosticsModeSummaryRow" in settings
assert "else if gestureMode == .brightness" in screen
assert "legacyISOFormatter" in diagnostics and "timestamp: parsedTimestamp ?? Date()" in diagnostics
assert "connection.currentPath?.remoteEndpoint" in handoff
assert "var targetDeviceType" not in handoff
assert "let movieBytes = [UInt8](movieBox)" in demuxer
assert "parseRoot(_ bytes: [UInt8]" in demuxer
print("v1.0.81 audit regression gates passed.")
PY
