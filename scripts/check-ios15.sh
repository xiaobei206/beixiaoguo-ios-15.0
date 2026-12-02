#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

grep -q 'iOS: "15.0"' project.yml || { echo "project.yml must target iOS 15.0"; exit 1; }
grep -q 'IPHONEOS_DEPLOYMENT_TARGET: "15.0"' project.yml || { echo "missing explicit iOS 15.0 deployment target"; exit 1; }
grep -q '.iOS(.v15)' BeixiaoguoCore/Package.swift || { echo "Core package must support iOS 15"; exit 1; }
grep -q 'exact: "1.0.0"' BeixiaoguoCore/Package.swift || { echo "SDK must be pinned to exact 1.0.0"; exit 1; }

if grep -R -n -E '@Observable|@Bindable|NavigationStack|NavigationSplitView|LabeledContent|ContentUnavailableView|presentationDetents|toolbarBackground|toolbarColorScheme|scrollContentBackground|containerRelativeFrame|safeAreaPadding|fontWeight|^[[:space:]]*Tab\(|\.defaultRate' Beixiaoguo BeixiaoguoCore/Sources --include='*.swift'; then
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
grep -Fq 'A little joy, every time you open the app.' Beixiaoguo/Views/AboutView.swift || {
  echo "About page must include the agreed bilingual dedication."
  exit 1
}
echo "Static iOS 15.0 compatibility and UI regression checks passed."
