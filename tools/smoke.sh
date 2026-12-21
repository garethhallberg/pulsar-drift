#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo build --locked --release -p drift-ffi
swiftc -O -import-objc-header crates/drift-ffi/drift.h app/Drift/Media.swift app/Drift/Session.swift app/Drift/Project.swift app/Drift/Repair.swift app/Drift/Export.swift app/Drift/Extend.swift tools/Smoke.swift target/release/libdrift_ffi.a -framework CoreAudio -framework AudioToolbox -o target/smoke
target/smoke
