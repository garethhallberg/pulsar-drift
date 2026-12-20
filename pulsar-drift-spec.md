# Pulsar Drift

**Product and technical specification · Draft 0.3 · 19 December 2026**

Personal field recording editor, soundscape composer and sampler for Gareth Hallberg’s Sunk Island music projects. Target machine — Apple M1 MacBook Pro with 16 GB unified memory.

## 1. The musical goal

Turn a handful of recordings into an evolving place you can play, capture and sample. The primary workflow is to compose a soundscape, listen until something interesting happens, then keep the moment. A later instrument mode lets a MIDI performance shape the soundscape itself.

The first practical challenge is to take ten seconds of passing traffic, remove an interruption and make three minutes of believable ambience. The result should work under a track and stand up to listening in isolation.

**Scope.** Drift is for personal use. Software sales, distribution, accounts, cloud services and cross-platform packaging are outside scope. Keep recordings and processing on the Mac. Once dependencies and any selected models are installed, the workflow must work offline.

**Architecture.** Build a standalone native macOS app with SwiftUI, using AppKit where needed. Rust handles audio processing, capture and offline rendering. Playback uses Core Audio through `cpal`. Start with WAV exchange. Later integration with Pulsar Studio can add direct transfer or shared transport. See the [accepted technology decisions](pulsar-drift-tech-stack.md).

## 2. First experiment — ten seconds on Hessle Road

Run this experiment before building the full editor. A small local command-line tool is sufficient. The deliverables are auditionable WAV files, the settings used and a short listening and performance log.

1. Choose a ten-second recording with steady road noise and one identifiable pass-by. Keep a second example with a short unwanted voice or bump for the repair test.
2. Mark a quiet stretch of road noise and the boundaries of the pass-by. Repair the interruption in a copy. Use the same approved source for all extension methods.
3. Make a simple repeated loop as a listening reference. Render a procedural version and, where supported locally, an audio-conditioned continuation and a hybrid arrangement.
4. Give each candidate the same duration and comparable perceived loudness. Hide method names during audition. Listen once on headphones and once underneath a Pulsar track.
5. Record the best take, timestamps of defects, elapsed time, peak memory, swap growth and any effect on playback. Save the actual audio alongside the seed and model version.

Repeat the comparison with 30 and 60 seconds from the same session. Keep the listening conditions and target length fixed. Record the shortest convincing source and how much clean background and how many distinct events it contains. Prefer a real bed with separately approved events when it wins the blind test.

Suggested prompt for the audio model or the optional planner:

> Keep the same roadside perspective and distant tyre noise. Let an occasional heavier diesel vehicle pass. Thin the traffic out in the final minute. Avoid speech, horns and music.

| Check | Proposed pass criterion |
| --- | --- |
| Duration | Each final file is exactly 180 seconds, including overlaps and the original opening. At 48 kHz this is 8,640,000 frames per channel. |
| Continuity | No obvious cut, abrupt perspective change or conspicuous ten-second pattern on a full listen. Check each join separately as well. |
| Content | No intelligible speech, invented music or unwanted horns in the selected take. Quieter periods still sound like the same road. |
| Repair | The interruption no longer distracts. Traffic continues across the edit without an obvious hole or metallic smear. |
| Loop mode | Listen through the end-to-start transition three times. No click, doubled vehicle or sudden change in ambience. |
| Local operation | The job completes without uploading audio. Cancel and retry work. Record render time without imposing a real-time deadline. |

**Decision rule.** Keep the simplest method that produces a take worth using. If the model produces convincing individual events but loses the location over time, use those events over the real background. If no method passes, record a longer clean stretch and document what the ten-second source lacked.

## 3. First usable editor

The editor is complete when a recording can become a reusable sample without any model installed. The proposed layout places source files and saved takes on the left, waveform lanes in the centre, the selected clip’s controls on the right and transport, meters and retrospective capture within reach at all times.

### Import and clean

- Accept mono and stereo WAV, AIFF and iPhone M4A recordings. Decode to a project working format while preserving the original file and its sample rate metadata.
- Show a zoomable waveform with time selection, loop audition, trim, split, fades, reverse and undo/redo. Save edit decisions independently of source audio.
- Offer high-pass filtering for rumble, a tunable notch for hum and a gain envelope for isolated intrusions. Allow a selection to be replaced with a crossfaded patch from another part of the recording.
- Provide level-matched original and processed audition. For aligned edits, offer a difference monitor so the user can hear what the processing changed. A replacement patch also contributes to that difference.
- Later, add spectral selection, noise-profile reduction, source isolation and AI repair. Let the user mark what to retain or remove and preview several repairs. Overlapping voices and traffic may be inseparable. Always retain the untreated take.

### Field library

Keep a local, searchable catalogue of recordings with location, recording date, weather, tags and favourite regions. Save individual events with their parent recording and boundaries. Reuse them across projects. Copy the referenced media into a portable project so changes to the catalogue cannot break it.

### Compose

Each lane references a source or saved take. Give it independent start offset, in/out markers, gain, pan, mute, solo, fades, reverse, playback rate and loop crossfade. Rate initially changes speed and pitch together. Independent pitch shifting and time stretching are later enhancements.

Support one-shot, continuous loop and intermittent playback. For intermittent events, set a minimum and maximum wait after each event ends, playback probability and bounded gain and pan variation. A saved seed reproduces the event schedule. Default to elapsed time so environmental layers can drift freely against a sequenced track.

**Example project — Humber at dusk**

| Lane | Behaviour | Starting mix |
| --- | --- | --- |
| Water against dock walls | 37-second loop | Slightly left |
| Distant diesel engine | 53-second source region at 65% speed | Centre, low in the mix |
| Wind in rigging | 23-second loop | Slowly pan across the right side |
| Ship’s horn | One shot with a random 45–100 second wait | Distant, with a long reverb tail |
| Dock machinery | 41-second loop | Slightly left, filtered |

Add per-lane EQ and filtering, shared reverb and delay sends, and automation for gain, pan and filter cutoff. Let a tail decay naturally when its source stops. For an exact-length export, preview the end fade or wrap the tail into the loop.

### Performing the environment

Map one Wind control to several lanes with adjustable ranges. A rising wind can bring up rigging and water, trigger more loose-metal rattles and soften distant machinery. Record the gesture as editable automation. Allow each mapping to be bypassed.

Give each lane a Distance control that lowers direct level, rolls off high frequencies and changes the balance of direct and reverberant sound. Keep the underlying mix controls editable. Test by moving a horn towards the horizon while the quay stays close.

### Capture and export

Keep the most recent 60 seconds of the stereo master after effects and before monitor volume. Capture the last 5, 10, 30 or 60 seconds with one action. If less history exists, show and save the available duration. Keep history on transport stop so a moment can still be rescued. Clear it on project change.

Capture copies what was heard, including random events and effects. It must never rerun the arrangement to reconstruct the moment. Snapshot the relevant frames before the circular buffer overwrites them. Write the file in the background without interrupting playback.

Open the new take for trimming, fades, reverse, optional peak normalisation and loop-point editing. Export the whole scene, a selection or a captured take. Offer a stereo 24-bit PCM WAV by default and 32-bit float as an option. Warn before integer export if peaks exceed full scale. Verify the exported file in Pulsar Studio.

## 4. Extend

Extend operates on an approved clip or a bounced scene. Each render creates a new take. The original and the current arrangement remain playable while the job runs.

| Control | Proposed behaviour |
| --- | --- |
| Target duration | Total output length, initially 3:00, including the source when retained |
| Method | Procedural, AI continuation or hybrid. Disable unavailable methods with a reason. |
| Preserve opening | Keep the chosen source at the start. Show any transition region that will change. |
| Variation | Limit changes to event selection, spacing, level, pan and rate. Expose the underlying ranges. |
| Event density | Control the frequency of marked events. Optionally draw a curve across the render. |
| Prompt | Optional description of location, changes over time and unwanted sounds |
| Takes and seed | Start with one take. Allow a batch of four with distinct recorded seeds. |
| Seamless loop | Prepare an end-to-start join and preview it before export. Preserve target duration. |

If a seamless join would alter a protected opening, edit the end against a copy of the opening. If the result still sounds wrong, flag the conflict and let the user choose which constraint to relax.

### Procedural extension

Build a continuous bed from the marked steady regions. Choose joins with similar level and spectral balance, crossfade linked stereo channels together and avoid repeating the same section consecutively when alternatives exist. Keep distinctive events intact and schedule them separately. Exclude those events from the bed to avoid hearing the same car twice.

Where the source has no usable bed, ask for a different region or an additional recording. Offer granular processing as a creative texture option. Keep recognisable vehicle movements intact in naturalistic mode.

### AI continuation

Evaluate **Stable Audio 3 Small SFX** as the first local candidate. Verify the installed backend supports conditioning on the actual recording, continuation, channel layout and the required duration. Test a short continuation before attempting a full render. Treat Apple Silicon acceleration, memory use and output quality as experiment results.

For a backend with a verified 120-second window, one possible schedule is:

1. Keep seconds 0–10 and generate through second 100.
2. Give the next call seconds 90–100 as context and generate 80 new seconds.
3. Align the returned context with the first render. Keep only one copy of the shared ten seconds. Audition the boundary and repair any discontinuity. Confirm the final frame count.

If a backend returns only new audio, prepend the retained material once. For shorter windows, repeat with a bounded context. Check for gradual changes in road surface, apparent microphone distance or stereo width. Reject poor sections individually.

### Hybrid extension

Use the original recording for the continuous bed. Generate short candidate events such as a passing lorry, audition them individually and add approved events to a reusable pool. Let Drift schedule these with the same controls as recorded events. Changing the arrangement seed can then produce another three minutes without rerunning the model.

## 5. Local processing and project storage

| Component | Responsibility |
| --- | --- |
| Audio engine | Playback, scheduling, effects, metering and rolling capture. Keep disk access, inference and blocking calls off the audio callback. |
| Background worker | Run media preparation, analysis, procedural processing and export off the audio thread. Use a separate local Python process for optional model inference. |
| Ollama, optional | Translate a description into a validated plan containing time ranges, event types, density and prompts. Allow manual editing and bypass. |
| Audio model, optional | Produce waveform candidates from source audio and instructions. Report which operations the installed backend actually supports. |
| Project store | Keep original media, edit decisions, arrangements, generated assets, captures and render history together. |

On the 16 GB Mac, start with one inference job at a time. Release the planner model before loading the audio model when needed. If rendering disrupts playback, offer to defer work until transport stops. Never stall the audio callback waiting for a job.

Jobs move from queued to running, then to completed, failed or cancelled. Show the current stage and completed sections. Preserve completed takes on cancellation or failure. Write to temporary files, validate duration and readability, then publish finished takes. Retry failed sections from saved inputs. Ignore completions from a different open project.

Use a versioned project manifest with relative media paths. Store source IDs, regions, settings, automation, seed, prompt, model and backend versions, and output filenames. Persist rendered WAVs because a seed alone may not recreate a model output. Reopen projects without loading Ollama or an audio model. Report missing media and offer relinking.

## 6. Play — subsequent instrument work

| Mode | Behaviour |
| --- | --- |
| Static | Assign a captured sample to a root note. Transpose across MIDI keys with velocity sensitivity, an amplitude envelope and optional sustain loop. |
| Organic | Vary start point, pitch, filter, pan and gain within user limits on each note. Layer balance is available when the original layers are saved. |
| Generative | Assemble each voice from preloaded source regions and approved events using saved rules. Cap polyphony and fade stolen voices. |

Save either a single bounced sample or a playable preset with its source layers. A stereo bounce cannot recover independent layer controls. All note responses use locally available audio. New AI material joins the pool only after rendering and approval.

Prioritise a playable XY pad blending four scenes as the first performance experiment after capture is reliable. Keep pad slicing and granular playback for later. Assign open water, industrial docks, woodland and urban traffic to the corners. Record the movement as automation and capture the result through the same master buffer.

## 7. Delivery order and acceptance

| Stage | Demonstration required |
| --- | --- |
| 0 · Feasibility | Compare the three-minute traffic renders and record the listening decision. Document any unavailable model features. |
| 1 · Live soundscape | Play three independent loops and an intermittent event. Vary the mix, stop and rescue a moment. Verify a 30-second capture across a buffer wrap. |
| 2 · Editor and sampling | Import an iPhone recording, repair a region, save and reopen with the same timing, trim a capture and audition its WAV in Pulsar Studio. |
| 3 · Procedural extension | Render an exact-length procedural take offline. Cancel a second job during playback. |
| 4 · Optional generation and repair | Enable only methods that passed the listening experiment. Compare a real bed plus approved events with full continuation. |
| 5 · Instrument and integration | Play an A minor chord from a saved preset, hear controlled variation and capture without inference. Compare WAV exchange with a direct Send to Pulsar Studio action during a Sunk Island session. Evaluate shared transport and MIDI separately. |

**First usable release** covers stages 1–3. Run stage 0 alongside the first native playback milestone and use its findings before building the full editor. Catalogue search, macro automation and four-scene performance can evolve independently of the release. No model is required.

## 8. Implementation references

- [Stable Audio 3 inference code and examples](https://github.com/Stability-AI/stable-audio-3) — check continuation, model limits and backend support against the installed version.
- [Stable Audio 3 Small SFX model card](https://huggingface.co/stabilityai/stable-audio-3-small-sfx) — review model access and terms for any generated sounds used in released music.
- [Ollama structured outputs](https://docs.ollama.com/capabilities/structured-outputs) — constrain the optional arrangement planner to a schema and validate ranges locally.
