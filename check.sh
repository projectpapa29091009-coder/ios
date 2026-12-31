#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -frontend -parse Aftervox/*.swift
swiftc -swift-version 5 Aftervox/Core.swift Checks/main.swift -o "$scratch/check"
"$scratch/check"
plutil -lint -- Aftervox/Info.plist Aftervox.xcodeproj/project.pbxproj
if command -v xcodebuild >/dev/null; then
  xcodebuild -project Aftervox.xcodeproj -scheme Aftervox -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$scratch/build" CODE_SIGNING_ALLOWED=NO build
else
  echo 'Xcode unavailable. Skipped Apple SDK and simulator build.'
fi
