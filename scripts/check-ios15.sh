#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

grep -q 'iOS: "15.0"' project.yml || { echo "project.yml must target iOS 15.0"; exit 1; }
grep -q 'IPHONEOS_DEPLOYMENT_TARGET: "15.0"' project.yml || { echo "missing explicit iOS 15.0 deployment target"; exit 1; }
grep -q '.iOS(.v15)' BeixiaoguoCore/Package.swift || { echo "Core package must support iOS 15"; exit 1; }
grep -q 'exact: "1.0.6"' BeixiaoguoCore/Package.swift || { echo "SDK must be pinned to exact 1.0.6"; exit 1; }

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
grep -Fq 'return ZStack(alignment: .top)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player stage must keep its toolbar/status controls anchored to the top."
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
grep -Fq '5.0].map(Float.init)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Custom player speed controls must keep the 3x/4x/5x options."
  exit 1
}
grep -Fq 'toggleDualLock(isLandscape: isLandscape)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain touch/orientation dual lock."
  exit 1
}
grep -Fq 'toolbarIcon("tv")' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain local TV handoff."
  exit 1
}
grep -Fq 'showsPlaybackControls = true' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "AVKit playback controls must remain available beneath app controls."
  exit 1
}
grep -Fq 'allowsPictureInPicturePlayback = true' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain system picture-in-picture support."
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
# Do not attach a container-wide SwiftUI tap gesture to AVKit controls:
# doing so can compete with native play/pause and timeline interaction.
if grep -Fq '.simultaneousGesture(' Beixiaoguo/Views/PlayerScreen.swift ||
   grep -Fq 'UITapGestureRecognizer' Beixiaoguo/Views/PlayerScreen.swift; then
  echo "PlayerScreen must not install app-level tap recognizers over AVKit controls."
  exit 1
fi
# The time/battery capsule is the only persistent SwiftUI reveal affordance.
grep -Fq 'ClockBatteryPill {' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "Player must retain the persistent top clock/battery reveal button."
  exit 1
}
grep -Fq 'Button(action: onTap)' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The clock/battery capsule must be a local SwiftUI button."
  exit 1
}
grep -Fq 'ClockBatteryPill {' Beixiaoguo/Views/PlayerScreen.swift && grep -Fq 'revealControls()' Beixiaoguo/Views/PlayerScreen.swift || {
  echo "The clock/battery button must reveal the app toolbar."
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
