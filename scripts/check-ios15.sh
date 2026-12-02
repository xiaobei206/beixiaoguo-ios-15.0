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

echo "Static iOS 15.0 compatibility checks passed."
