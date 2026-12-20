#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
xcodebuild -project app/PulsarDrift.xcodeproj -scheme PulsarDrift -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/build" -quiet build
# Keep Finder's package timestamp in sync with the executable after incremental builds.
app="$PWD/build/Build/Products/Release/Pulsar Drift.app"
touch -r "$app/Contents/MacOS/Pulsar Drift" "$app"
