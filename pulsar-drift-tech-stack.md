# Pulsar Drift · Technology decisions

**Accepted · 19 December 2026 · Version 1.0**

Build a standalone, native macOS application. SwiftUI owns the interface. Rust owns the sound, from sample scheduling to Core Audio output. Drift and Pulsar Studio exchange WAV files first.

This document governs implementation. The [product specification](pulsar-drift-spec.md) defines the musical workflow and acceptance tests. Keep these decisions in force across milestones. Reopen one when a requirement changes or a measured problem warrants it. Record the evidence, replacement and date here before changing direction.

## 1. Stack

| Area | Decision |
| --- | --- |
| Target | Apple Silicon macOS. Test on the M1 MacBook Pro with 16 GB unified memory. Everything essential works locally and offline. |
| Application | Swift, SwiftUI and Xcode. Use standard Mac menus, commands, keyboard shortcuts, file panels, undo and accessibility. |
| Detailed editing | Start in SwiftUI. Embed an AppKit view for precise waveform interaction when needed. Consider Metal only if profiling shows a drawing bottleneck. |
| Audio engine | A dedicated Rust crate, `drift-engine`, shared by live playback, offline rendering and tests. |
| DSP | Reuse compatible processors from Studio’s `pulsar-dsp`. Keep Drift’s scene and lane behaviour in Drift. |
| Audio device | Rust via `cpal` to Core Audio. Use `rtrb` for bounded, single-producer/single-consumer queues. |
| Language boundary | Link a Rust static library into the Mac target. Expose a small C ABI through `drift-ffi` and wrap it in Swift. |
| Storage | Versioned JSON manifest and project-relative media files. Original recordings are immutable. |
| Optional generation | A separate local Python process for model inference. Ollama may propose an editable plan. Neither is required to build or run the editor. |

Drift has no web target, embedded web view, Tauri shell, JavaScript runtime or local UI server. AVAudioEngine is outside the playback architecture. Apple media frameworks remain available for file decoding.

## 2. Ownership and data flow

```text
SwiftUI / AppKit
    Swift project controller and engine client
           │ commands ↓       ↑ status, meters, job results
    C ABI · drift-ffi
           │
    Rust control thread ───── background media and render jobs
           │                               │
    bounded queues                 offline drift-engine
           │
    live drift-engine + pulsar-dsp
           ├── stereo master → capture history → background WAV writer
           └── monitor gain → cpal → Core Audio
```

**Swift** owns the document, selection, undo history and display state. It sends edits and transport commands, then displays engine positions and meters at UI cadence. A waveform view reads cached peaks at the appropriate zoom level. UI timers never schedule sound.

**Rust** owns decoded playback buffers, the sample clock, seeded event scheduling, interpolation, loop joins, effects, mixing, metering and capture. Use the same renderer with a separate state instance for offline work. Freeze the scene, seed and source references when a job starts. A render must leave the live transport untouched.

**The bridge** exposes opaque engine handles, fixed-width values, explicit buffer lengths and status codes. Give each allocation one owner and an explicit release path. Copy borrowed inputs before the call returns unless ownership is explicitly transferred. Keep Swift objects, Rust collection layouts, exceptions and unwinding out of the ABI. Stop the stream and drain outstanding work before releasing its resources.

## 3. Real-time rules

- Prepare buffers and processors off the audio thread. No allocation, deallocation, locks, disk access, logging, inference or Swift callbacks in the render callback.
- Serialise UI commands on the control side. Coalesce continuous parameter changes and report rejected commands. Never silently lose a stop or capture request. Meter updates may be dropped.
- Smooth parameter changes. Transfer prepared resources by handle and reclaim retired buffers on a background thread.
- Keep 60 seconds of stereo master history after effects and before monitor gain. Preserve it on stop and clear it on project change. Pin or swap preallocated blocks before reuse so a worker can write the exact requested frames without delaying playback.
- Store positions in sample frames. Use 48 kHz stereo floating point as the initial working format. Preserve source rate and channel metadata. Handle device rate differences at the output boundary.

## 4. Files and background jobs

Import mono and stereo WAV, AIFF and iPhone M4A. Choose between Symphonia and Apple codecs per format using real fixtures. Verify duration, channel order, sample rate and decode errors. Keep decoder choice behind the import boundary. The editor must operate without Python.

Save originals, regions, edit decisions, scene settings, automation, seeds, captures and render history together. Include generated audio and model provenance when present. Write new assets to temporary files, validate them and publish atomically. Identify jobs by project and job ID so a late completion cannot modify another project.

Export stereo 24-bit PCM WAV by default with optional 32-bit float. Warn before integer clipping. Verify exported samples in Pulsar Studio. A failed or cancelled model job must leave completed takes and ordinary playback available.

## 5. Sharing with Pulsar Studio

Studio’s Rust host already uses `cpal` and `rtrb`. Its existing sample slot is limited to 15 seconds at 24 kHz. Drift needs long stereo recordings, independent lane clocks and rolling capture. Give it a dedicated renderer and reuse DSP selectively.

Start with Studio’s filters, smoothing, effects and loudness measurement where tests confirm the desired behaviour. Review device management and offline rendering for reuse before duplicating them. Keep the Studio rack, sequencer and Tauri host independent.

A future shared `pulsar-core` workspace could hold `pulsar-dsp`, device support and media utilities. Extract a component when both apps have a tested use for it. No Studio migration is required to start Drift. Direct sample transfer, shared transport and MIDI remain later workflow decisions.

## 6. Build and verification

Keep the Xcode app and Cargo workspace in this repository. Use the following layout.

```text
app/                   SwiftUI app, Xcode project and Mac tests
crates/drift-engine/   Device-independent renderer and DSP tests
crates/drift-native/   Device stream, queues and background services
crates/drift-ffi/      Static library and public C header
tools/                 Listening experiments and optional model worker
```

Build the matching Rust library as part of the Xcode build. Keep the engine testable with Cargo without a Mac window, audio device or model. Test the C boundary from Swift, including teardown, invalid input and repeated project changes.

The first native milestone is a SwiftUI window that plays three independent loops and one seeded intermittent event. Verify that a 30-second capture spanning the history wrap matches the rendered frames exactly, including after stop and with monitor volume reduced. Run the Hessle Road comparison alongside this work. Record listening results separately from automated checks.
