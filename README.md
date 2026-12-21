# Pulsar Drift

Native macOS soundscape sketchpad for Sunk Island. Build and save layered scenes, play them live and capture moments as WAVs.

See the [roadmap](ROADMAP.md) for release milestones, outstanding checks and the next build.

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

Open **Help → Pulsar Drift Tutorials** for a separate guide window covering crops, layers, extension and export.

- Use **Rename** to change a layer label without renaming its source. **Duplicate** copies the full layer including mix settings, repairs and extension marks. If both layers play, their levels add together.
- The editor remembers zoom, scroll position, selection and cue for each layer while the project stays open.
- In the **Selection** menu use **⌃⌥←** or **⌃⌥→** to nudge the start by one frame. Hold Shift as well for the end. Drag the orange circles for fades.

[Crop a sample step by step](docs/cropping-a-sample.md) covers selection, listening, fades, trimming and saving a separate WAV.

Open the waveform button on a layer or choose **Edit waveform** in its inspector. For a captured take, use **Add layer** first. The two traces show left and right channels in original source time. Trimmed audio stays visible at reduced brightness.

- Drag across the source to select audio, then drag either boundary to adjust. Fit selection zooms to the marked frames. Use the magnifiers and scroll slider to navigate.
- Opening the waveform editor stops scene playback. Press **Space** or **Play selection** to hear just that range once. Click to place a white playhead without changing the crop. Space now plays from the cue to the selection boundary, or to the playback region or source boundary if outside the selection. Clear it with the × beside its time. Press Space again to stop early. **Loop selection** repeats the range with the loop crossfade. Both auditions bypass mute, solo and event waits and feed the master capture buffer.
- Return to **Layers** to play the full scene. A new layer and its original are both in the mix unless muted or soloed.
- **Crop to selection** sets the layer’s playback boundaries. The orange fade indicators follow the selection and show the fade lengths heard during preview. Adjusting a fade also updates the layer. Selecting audio alone leaves the trim and saved fades unchanged. Reverse swaps the playback direction while keeping the original timeline. Fades follow the playback direction.
- **New layer** copies the selection into an independent loop with the same source and mix controls. The original layer stays in the mix.
- Use ⌘Z and ⇧⌘Z for the selected layer’s waveform edits. Reset trim restores the entire source without fades or reverse. Undo history is per session. Save stores the edits without modifying the recording.

## Repair

Open **Edit waveform → Repair** and stop playback before applying changes. The waveform shows the processed signal in original source time.

- For wind rumble, enable **High-pass**, set the cutoff from 20 to 300 Hz and choose **Apply filters**. For mains hum, enable **Hum notch** and choose 50 or 60 Hz, or tune it from 40 to 400 Hz. Both filters act on the whole layer.
- For a short intrusion, select the affected audio and choose **Reduce gain**. Edges control the duration of the smooth transition at each end, capped at half the selection length.
- For a replacement, select clean background and click **Mark clean audio**. Drag a separate selection around the interruption and click **Patch selection**. Drift uses the required length from the beginning of the marked source. Include a little clean audio on either side of the interruption for the fades.
- **Loop selection** lets you compare Original, Processed and Difference without restarting playback. Match levels attenuates the louder side using stereo RMS over the selection. Difference plays original minus processed without level matching. A patch contributes both removed and replacement sounds. Captures include the audition just as heard before monitor volume.
- Orange marks show gain edits and cyan marks show patches. Select an edit in the list to return to it. Remove individual edits, undo and redo, or clear all repairs. Edits run in list order, drawing patch material from the untreated source. Filters run last. The original file stays untouched.

## Prepare a sample

Use **Edit waveform → Sample**. The ruler reads seconds. Enter exact start and end frames at 48 kHz or adjust them with the steppers. The end is exclusive. ⌘A selects the full recording and ⌘T trims to the selection.

- **Snap to zero crossings** searches within 10 ms of each endpoint for a quiet crossing of the stereo sum. Both channels stay aligned. An endpoint stays put if no crossing is found.
- **Trim silence** trims the selection to frames that reach the threshold in either channel. Undo with ⌘Z.
- **Split at selection start** turns a playback region into two simultaneous, independent layers. It needs one free layer. The second part opens in the editor. Remove the new layer and undo the trim on the first to revert.
- **Set loop to selection** applies the range as loop points. Crossfade adjusts the overlap up to one second or a quarter of the region, whichever is shorter. Audition with Loop selection.

## Export and sample library

Press **⌘E** for a stereo WAV. Choose 16-bit or 24-bit PCM or 32-bit float at 24, 44.1, 48 or 96 kHz. Exports are limited to ten minutes of output. Turn off **Include repairs and filters** for the untreated source with the same timing. Optional peak normalisation runs after sample-rate conversion, using one gain for both channels. An integer export above full scale is blocked before the destination changes.

- **Selection** in the waveform editor and **Layer** print one pass with playback speed, reverse and fades, before mixer level, pan, distance and scene wind. **Bake loop crossfade** prints one repeating cycle, shortened by the overlap.
- **Scene** renders from the start for the specified duration, including the layer mixer, mute, solo and seeded event timing. The renderer takes a snapshot and runs independently of playback and capture. Monitor volume is excluded.
- Choose **Save in sample library** to keep a named WAV with waveform, location, tags, date and favourite status in `~/Music/Pulsar Drift/Samples`. Use **⌘L** to search, filter favourites and audition through the monitor without recording the preview into history. Drag a sample to the layers or click **+**. Samples used as layers travel with the project.

## Extend a recording

1. Select a layer and click **Extend…**. To extend a scene, export it as a WAV and add that file as a layer first.
2. Drag across steady sound and click **+ Background**. Mark cars, voices and other distinctive sounds with **+ Event**, leaving a little ambience at each end for the fades. Events are excluded from the background even when the marks overlap. Leave at least half a second of uninterrupted bed inside the playback region.
3. Choose a total length from 1 to 600 seconds. **Preserve opening** includes the repaired playback region at its original speed, before fades, reverse and mix. Its final 100 ms (yellow) crossfade into the bed. Allow at least half a second for new audio. Turn preservation off to start with a newly assembled bed.
4. Set the seed and the ranges for event waits, attenuation, pan and speed. Waits run from the end of one event to the start of the next. Only whole events that fit are scheduled. **Four consecutive seeds** renders four variations in order.
5. Click **Render take**. The scene can keep playing. Cancel stops the current job and keeps completed takes. **Prepare loop** blends the tail towards the opening at the chosen duration. Check the seam with **Join ×3** before using it.
6. Listen to the latest result in Extend or compare the batch under **Layers → Saved takes**. **Add layer** loads the WAV. A prepared loop added from the project uses zero extra loop overlap.

Renders are 48 kHz stereo 32-bit float WAVs in `~/Music/Pulsar Drift/Takes`. Saving a project includes its takes, source marks and render settings. Reuse the same audio, marks, settings and seed to reproduce a take. Extension runs locally using recorded material. AI continuation is unavailable.

Version 0.7 reads 0.2–0.6 projects. Saving writes version 5 of the project format. Use Save As to keep a copy for older builds.

## Projects

Use the Project menu or File → New Project (⌘N), Open Project (⌘O), Save (⌘S) and Save As (⇧⌘S). A dot after the title marks unsaved changes. Save As switches to the new copy. Opening or creating a project stops playback and clears the rolling history. Capture anything you want to keep before switching, quitting or reconnecting audio.

Each .drift package contains a versioned JSON manifest, copies of the original recordings used by the layers, embedded demo audio and the takes captured in that project. Keep source recordings available until the first save completes. Afterwards you can move the package on its own. The mixer, monitor, scene wind, selected layer, event settings and random seeds are restored. Playback starts from the beginning.

The takes list also shows the Mac’s local WAV library. A folder symbol marks project takes. Other local recordings only travel with the project if used in a layer. WAVs in Music remain available after discarding a scene. Use File → Reconnect Audio after changing output devices.

## Checks

- `cargo test --locked --release` tests procedural extension, repairs, the mixer and rolling history without a device.
- `tools/test-project.sh` checks extension duration, seeds, batches, standalone packages, original recordings, saves, moves and failure recovery in a temporary folder.
- `tools/smoke.sh` runs a muted Core Audio session through the Swift bridge, captures after stop, verifies the WAV and imports it again. It needs a stereo output device.
- Format Drift sources with `rustfmt --edition 2021 crates/*/src/lib.rs`.

See the [product spec](pulsar-drift-spec.md) and [technology decisions](pulsar-drift-tech-stack.md). A real Hessle Road recording is still needed for the listening experiment.
# pulsar-drift
