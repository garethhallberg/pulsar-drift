#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
xcodebuild -project app/PulsarDrift.xcodeproj -scheme PulsarDrift -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/build" -quiet build
