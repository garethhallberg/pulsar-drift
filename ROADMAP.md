# Pulsar Drift roadmap

**Current build · 0.7** — Sample editing and tutorials

**Next · 0.8** — Perform a blend of four soundscapes and capture it as a sample.

Drift turns field recordings into evolving soundscapes for Sunk Island. The working sequence is to edit a recording, build a scene, perform it and keep the best moments. Playback and capture must keep working offline on the target 16 GB M1 Mac.

See the [product specification](pulsar-drift-spec.md) for the listening experiments and [technology decisions](pulsar-drift-tech-stack.md) for the native SwiftUI and Rust architecture. The [README](README.md) covers building and using the app.

## Built through 0.7

Each row gives a practical check to repeat when changing that part of Drift. Open listening and integration checks are tracked separately below.

| Version | Implemented | Acceptance check |
| --- | --- | --- |
| 0.1 | Core Audio mixer, loops, intermittent events and rolling capture | Play three loops and a horn, run past the buffer wrap, stop and recover the last 30 seconds. |
| 0.2 | Portable project packages and app icon | Save, move and reopen a project. Confirm its media, takes, mix and seeds survive the move. |
| 0.3 | Stereo waveform, non-destructive trim, fades, reverse and undo | Trim a region, reverse it and undo both edits. Confirm the original recording is intact. |
| 0.4 | Local repairs, patches, filters and comparison playback | Patch an interruption from clean background. Compare Original, Processed and Difference, then undo and redo the repair. |
| 0.5 | Sample library and offline WAV export | Export a selection, layer and scene. Find a saved sample by tag and audition it without adding it to capture history. |
| 0.6 | Procedural extension, event marks, loop preparation and seeded batches | Extend ten seconds to exactly 8,640,000 stereo frames at 48 kHz. Cancel another render during playback and keep completed takes. |
| 0.7 | Crop to selection, fade handles, playhead, frame nudges, layer names, duplication and Help tutorials | Duplicate and rename a layer. Cue inside its selection, crop the copy and confirm the original is unchanged. Switch views and recover the zoom and selection. Reopen the project and check both names. |

## Open checks

- [ ] **Editing on a real recording.** Follow the [cropping tutorial](docs/cropping-a-sample.md) on an iPhone recording. Repair a region, save and reopen, then export the cut and audition it in Pulsar Studio. Check the attack, tail and timing.
- [ ] **Hessle Road listening test.** Compare a simple loop with procedural extension using the same ten seconds of traffic. Match loudness, hide method names and listen on headphones and under a track. Repeat with 30- and 60-second sources. Save the WAVs, settings, defect timestamps and shortest convincing source. Synthetic tests establish duration and repeatability only.
- [ ] **Missing media.** Let the user locate a missing recording and verify it before updating the project. Preserve the existing package if relinking fails or is cancelled.

## 0.8 · XY performance pad

**Goal** — Play four environments as one continuous performance.

- [ ] Assign a scene to each corner. Start with open water, industrial docks, woodland and urban traffic.
- [ ] Move the puck live. At each corner hear only its scene. Cross the centre and edges without clicks, sudden level jumps or playback interruptions.
- [ ] Record a movement, save the project, reopen it and replay the same path with the same timing.
- [ ] Offer optional slow automatic movement. Let the player take control immediately.
- [ ] Capture the last 30 seconds of a performance through the master buffer, save it to the sample library and audition the result.

**First build** — Prove live blending and capture on the M1 before adding automation. Check CPU load, memory and audio dropouts with all four scenes playing.

## 0.9 · Local generation experiments

**Goal** — Find out which generated sounds earn a place alongside field recordings. Model support depends on the listening results.

- [ ] Test local generation of individual events. Audition, reject or approve each event before scheduling it in a real background.
- [ ] Add hybrid arrangements and full audio continuation, where available, to the blind Hessle Road comparison. Record model versions, seeds, render time, peak memory, swap growth and playback impact.
- [ ] Document which methods passed and why. Expose only those methods. Explain unavailable options in the app.
- [ ] Cancel a generation job during playback. Reopen the project offline with the model unavailable and play the approved WAVs.

## 1.0 · Playable instrument and Pulsar Studio

**Goal** — Play a saved Drift sound from a MIDI keyboard and use the performance in a Sunk Island session.

- [ ] Map a sample to a root note with pitch tracking, velocity, an ADSR envelope and an optional sustain loop.
- [ ] Play an A minor chord with bounded variation in start position, pitch, filter, pan and gain. Check that voice stealing fades cleanly at the polyphony limit.
- [ ] Save and reopen the preset. Play and capture it using preloaded audio with no model running.
- [ ] Compare direct **Send to Pulsar Studio** with WAV exchange in a real session. Verify timing and audio on arrival. Evaluate shared transport separately.

## Later ideas

Granular synthesis, sample slicing, performance pads, spatial audio and an AUv3 instrument remain candidates for later releases.

## Keeping this current

When a build lands, move its implemented work into the table and retain a repeatable acceptance check. Carry unfinished listening tests and known issues forward. Update the product specification when the intended behaviour changes.
