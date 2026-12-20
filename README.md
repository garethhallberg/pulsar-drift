# Pulsar Drift

Native macOS soundscape sketchpad for Sunk Island. Build and save layered scenes, play them live and capture moments as WAVs.

## Run

Open [PulsarDrift.xcodeproj](app/PulsarDrift.xcodeproj) and run PulsarDrift on My Mac, or build from the repository root with `tools/build.sh`. The latter puts the app in `build/Build/Products/Release/Pulsar Drift.app`.

Use an Apple Silicon Mac, macOS 14 or newer, Xcode and Rust with Cargo. Keep the Pulsar Studio checkout beside this directory for `../pulsar-studio/crates/pulsar-dsp`. The Xcode build runs Cargo. The generated project is checked in. Regenerate with `cd app && xcodegen generate` after changing the project spec or source list.

## Listen and capture

1. Press Space to start the synthetic **Humber at dusk** demo. Three loops run independently. The horn plays at the start, then returns after seeded waits with slight level and stereo variation.
2. Click a waveform to select a layer. Try changing Scene wind and each layer’s Wind response. Distance softens the top end and reduces direct level. M and S mute and solo.
3. Import your own recordings or remove demo layers. The current limit is eight layers of up to ten minutes each, decoded into memory. Imported originals stay untouched.
4. Press Space to stop. Click 5s, 10s, 30s or 60s to rescue the end of the performance. Shorter histories save all available frames. Playback restarts from the beginning, while history retains audio from earlier passes.
5. Find the stereo WAVs in `~/Music/Pulsar Drift/Takes` or use **Add layer** to bring one back into the mix. Monitor volume has no effect on the file. Captures use 24-bit PCM, switching to 32-bit float for over-range peaks.

## Projects

Use the Project menu or File → New Project (⌘N), Open Project (⌘O), Save (⌘S) and Save As (⇧⌘S). A dot after the title marks unsaved changes. Save As switches to the new copy. Opening or creating a project stops playback and clears the rolling history. Capture anything you want to keep before switching, quitting or reconnecting audio.

Each .drift package contains a versioned JSON manifest, copies of the original recordings used by the layers, embedded demo audio and the takes captured in that project. Keep source recordings available until the first save completes. Afterwards you can move the package on its own. The mixer, monitor, scene wind, selected layer, event settings and random seeds are restored. Playback starts from the beginning.

The takes list also shows the Mac’s local WAV library. A folder symbol marks project takes. Other local recordings only travel with the project if used in a layer. WAVs in Music remain available after discarding a scene. Use File → Reconnect Audio after changing output devices.

Trimming, repair, extension and AI are future work.

## Checks

- `cargo test --locked --release` tests the mixer and rolling history without a device.
- `tools/test-project.sh` checks standalone packages, original recordings, saves, moves and failure recovery in a temporary folder.
- `tools/smoke.sh` runs a muted Core Audio session through the Swift bridge, captures after stop, verifies the WAV and imports it again. It needs a stereo output device.
- Format Drift sources with `rustfmt --edition 2021 crates/*/src/lib.rs`.

See the [product spec](pulsar-drift-spec.md) and [technology decisions](pulsar-drift-tech-stack.md). A real Hessle Road recording is still needed for the listening experiment.
# pulsar-drift
