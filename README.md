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

## Waveform editing

Open the waveform button on a layer or choose **Edit waveform** in its inspector. For a captured take, use **Add layer** first. The two traces show left and right channels in original source time. Trimmed audio stays visible at reduced brightness.

- Drag across the source to select audio, then drag either boundary to adjust. Fit selection zooms to the marked frames. Use the magnifiers and scroll slider to navigate.
- Stop scene playback and click **Loop selection** to hear the selected layer in isolation. This temporarily bypasses mute, solo and event waits. The audition goes through the master capture buffer. Stop the loop to restore scene playback settings.
- **Trim** sets the layer’s playback boundaries. Reverse and the fade sliders affect the playback region. Reverse swaps the playback direction while keeping the original timeline. Fades follow the playback direction.
- **New layer** copies the selection into an independent loop with the same source and mix controls. The original layer stays in the mix.
- Use ⌘Z and ⇧⌘Z for the selected layer’s waveform edits. Reset trim restores the entire source without fades or reverse. Undo history is per session. Save stores the edits without modifying the recording.

## Repair

Open **Edit waveform → Repair** and stop playback before applying changes. The waveform shows the processed signal in original source time.

- For wind rumble, enable **High-pass**, set the cutoff from 20 to 300 Hz and choose **Apply filters**. For mains hum, enable **Hum notch** and choose 50 or 60 Hz, or tune it from 40 to 400 Hz. Both filters act on the whole layer.
- For a short intrusion, select the affected audio and choose **Reduce gain**. Edges control the duration of the smooth transition at each end, capped at half the selection length.
- For a replacement, select clean background and click **Mark clean audio**. Drag a separate selection around the interruption and click **Patch selection**. Drift uses the required length from the beginning of the marked source. Include a little clean audio on either side of the interruption for the fades.
- **Loop selection** lets you compare Original, Processed and Difference without restarting playback. Match levels attenuates the louder side using stereo RMS over the selection. Difference plays original minus processed without level matching. A patch contributes both removed and replacement sounds. Captures include the audition just as heard before monitor volume.
- Orange marks show gain edits and cyan marks show patches. Select an edit in the list to return to it. Remove individual edits, undo and redo, or clear all repairs. Edits run in list order, drawing patch material from the untreated source. Filters run last. The original file stays untouched.

Version 0.4 opens 0.2 and 0.3 projects. Saving writes version 3 of the project format. Use Save As to keep a copy for older builds.

## Projects

Use the Project menu or File → New Project (⌘N), Open Project (⌘O), Save (⌘S) and Save As (⇧⌘S). A dot after the title marks unsaved changes. Save As switches to the new copy. Opening or creating a project stops playback and clears the rolling history. Capture anything you want to keep before switching, quitting or reconnecting audio.

Each .drift package contains a versioned JSON manifest, copies of the original recordings used by the layers, embedded demo audio and the takes captured in that project. Keep source recordings available until the first save completes. Afterwards you can move the package on its own. The mixer, monitor, scene wind, selected layer, event settings and random seeds are restored. Playback starts from the beginning.

The takes list also shows the Mac’s local WAV library. A folder symbol marks project takes. Other local recordings only travel with the project if used in a layer. WAVs in Music remain available after discarding a scene. Use File → Reconnect Audio after changing output devices.

Split, extension and AI are future work.

## Checks

- `cargo test --locked --release` tests repairs, the mixer and rolling history without a device.
- `tools/test-project.sh` checks standalone packages, original recordings, saves, moves and failure recovery in a temporary folder.
- `tools/smoke.sh` runs a muted Core Audio session through the Swift bridge, captures after stop, verifies the WAV and imports it again. It needs a stereo output device.
- Format Drift sources with `rustfmt --edition 2021 crates/*/src/lib.rs`.

See the [product spec](pulsar-drift-spec.md) and [technology decisions](pulsar-drift-tech-stack.md). A real Hessle Road recording is still needed for the listening experiment.
# pulsar-drift
