#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo build --locked --release -p drift-ffi
swiftc -O -module-cache-path "$PWD/build/ModuleCache.noindex" -import-objc-header crates/drift-ffi/drift.h app/Drift/{Media,Session,Project,Repair,Export,Extend}.swift tools/ProjectTests.swift target/release/libdrift_ffi.a -framework CoreAudio -framework AudioToolbox -o target/test-project
target/test-project
