import AVFoundation
import Foundation

@main
struct Smoke {
    static func main() { do { try run() } catch { print(error); exit(1) } }
    static func run() throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let host = drift_open(&message) else { throw DriftError(String(cString: message)) }
        defer { drift_close(host) }
        precondition(drift_mix(host,0,0.5))
        let tracks = (0..<4).map { Track.initial($0, Clip.demo($0), demo: true) }
        for t in tracks {
            let i = UInt32(t.id)
            precondition(drift_load(host,i,t.p,t.clip.samples,UInt32(t.clip.count)))
            var invalid = t.p
            invalid.speed = .nan
            precondition(!drift_edit(host,i,invalid))
        }
        var levels = [Double]()
        for solo in 0...4 {
            for t in tracks {
                var p = t.p
                p.solo = t.id == solo ? 1 : 0
                precondition(drift_edit(host, UInt32(t.id), p))
            }
            precondition(drift_play(host,true))
            Thread.sleep(forTimeInterval: 1.25)
            precondition(drift_play(host,false))
            Thread.sleep(forTimeInterval: 0.10)
            guard let capture = Capture(host, seconds: 1) else { throw DriftError("No frames") }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let audio = try Clip.read(capture.save(in: dir))
            precondition(audio.count == 48000)
            var energy = 0.0, filtered = 0.0, peak = 0.0
            var low = [0.0,0.0]
            for (i, sample) in audio.samples.enumerated() {
                let x = Double(sample)
                low[i%2] += 0.025 * (x - low[i%2])
                let hp = x - low[i%2]
                filtered += hp*hp
                energy += x*x
                peak = max(peak,abs(x))
            }
            let db = 10*log10(energy / Double(audio.samples.count))
            let high = 10*log10(filtered / Double(audio.samples.count))
            print(solo == 4 ? "Mix" : tracks[solo].clip.name, String(format: "RMS %.1f dBFS, high-passed %.1f, peak %.2f", db, high, peak))
            precondition(peak < 1 && db > -50)
            if solo < 4 { levels.append(high) }
        }
        // Avoid a bass-heavy layer disappearing behind water on small speakers.
        precondition(levels.max()! - levels.min()! < 9, "Demo balance regressed")
        guard let take = Capture(host,seconds: 5) else { throw DriftError("No output frames") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = try take.save(in: folder)
        let clip = try Clip.read(wav)
        let file = try AVAudioFile(forReading: wav)
        precondition(file.fileFormat.streamDescription.pointee.mBitsPerChannel == 24)
        precondition(clip.count == take.frames && clip.count > 24000)
        precondition(clip.samples.contains(where: { abs($0) > 0.01 }))
        // A muted event still auditions in isolation, reading only the marked
        // reversed section. The source outside the selection has opposite polarity.
        var test = tracks[0].p
        test.mode = 1
        test.mute = 1
        test.pan = 0
        test.gain = 0.5
        var samples = [Float](repeating: -0.25, count: 96000)
        for i in 12000..<24000 {
            samples[i*2] = 0.25
            samples[i*2+1] = 0.125
        }
        precondition(drift_load(host, 0, test, samples, 48000))
        let r = DriftRegion(start: 12000, end: 24000, fade_in: 0, fade_out: 0, reverse: 1, crossfade: 480)
        precondition(drift_preview(host, 0, r))
        Thread.sleep(forTimeInterval: 1.3)
        precondition(drift_play(host, false))
        Thread.sleep(forTimeInterval: 0.1)
        guard let loop = Capture(host, seconds: 1) else { throw DriftError("Missing preview") }
        let preview = try Clip.read(loop.save(in: folder))
        for i in 0..<preview.count {
            precondition(abs(preview.samples[i*2]-0.125) < 0.0001)
            precondition(abs(preview.samples[i*2+1]-0.0625) < 0.0001)
        }
        print("Isolated loop preview passed.")
        let dry = Clip(name: "Test", samples: samples)
        // Reproduce New layer -> narrower crop -> Space with the original still active.
        do {
            let editor = Session(startAudio: false)
            editor.volume = 0
            editor.tracks = [Track.initial(0, dry)]
            editor.connect()
            editor.editingWave = true
            editor.extract(6000..<36000)
            editor.waveRange = 12000..<24000
            editor.toggle()
            precondition(editor.selected == 1 && editor.audition?.start == 12000)
            precondition(editor.audition?.end == 24000 && editor.singlePass != nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.55))
            guard !editor.playing && editor.audition == nil && editor.history == 12000 else {
                throw DriftError("Crop failed to stop after 12000 frames. History \(editor.history)")
            }
            precondition(editor.current?.region == Region(6000,36000))
            editor.cue = 18000
            editor.toggle()
            precondition(editor.audition?.start == 18000 && editor.audition?.end == 24000)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            precondition(!editor.playing && editor.history == 18000 && editor.waveRange == 12000..<24000)
            editor.edit(1) { $0.region.reverse = 1 }
            editor.toggle()
            precondition(editor.audition?.start == 12000 && editor.audition?.end == 18001)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            precondition(!editor.playing && editor.history == 24001)
            editor.cue = nil
            print("Cue playback in both directions preserved the crop.")
            editor.toggle()
            editor.toggle()
            editor.toggle()
            RunLoop.current.run(until: Date().addingTimeInterval(0.55))
            precondition(!editor.playing && editor.error == nil)
            editor.editingWave = false
            editor.toggle()
            precondition(editor.playing && editor.audition == nil)
            editor.toggle()
        }
        precondition(drift_preview_once(host, 0, r, 42))
        Thread.sleep(forTimeInterval: 0.45)
        precondition(drift_finished_preview(host) == 42)
        guard let once = Capture(host, seconds: 1) else { throw DriftError("Missing single pass") }
        let pass = try Clip.read(once.save(in: folder))
        // Gain ramps up from zero on rewind. Check polarity throughout and
        // absolute level only after the mixer has settled.
        for i in (pass.count-12000)..<pass.count {
            guard pass.samples[i*2] >= 0 && pass.samples[i*2+1] >= 0 else { throw DriftError("Audio outside crop") }
        }
        for i in (pass.count-8000)..<(pass.count-1000) {
            precondition(abs(pass.samples[i*2]-0.125) < 0.0001)
            precondition(abs(pass.samples[i*2+1]-0.0625) < 0.0001)
        }
        print("New layer, isolated crop, automatic stop, rapid replay and scene transport passed.")
        let changes = Repairs(edits: [Repair(8000..<32000, edgeMS: 5, db: -12)])
        let wet = try changes.render(dry)!
        let pair = Track(id: 0, clip: dry, p: test, repairs: changes, rendered: wet)
        let ratio = pair.matchingRatio(12000..<24000)
        precondition(abs(ratio - 3.98107) < 0.001)
        precondition(drift_load_pair(host, 0, test, wet.samples, samples, 48000))
        precondition(drift_preview(host, 0, r))
        for (processed,original) in [(Float(1),Float(0)),(0,1/ratio),(0,1),(-1,1)] {
            precondition(drift_compare(host, processed, original))
            Thread.sleep(forTimeInterval: 0.3)
            guard let sample = Capture(host,seconds: 1) else { throw DriftError("Missing comparison") }
            let result = try Clip.read(sample.save(in: folder))
            let expected = 0.125 * (original + processed / ratio)
            for i in (result.count-512)..<result.count {
                precondition(abs(result.samples[i*2]-expected) < 0.0001)
            }
        }
        precondition(drift_play(host, false))
        Thread.sleep(forTimeInterval: 0.1)
        var elapsed: UInt64 = 0, history: UInt64 = 0, pk: Float = 0
        var positions = [UInt64](repeating: 0, count: 8)
        var meters = [Float](repeating: 0, count: 8)
        precondition(drift_poll(host, &elapsed, &history, &pk, &positions))
        let before = history
        _ = drift_levels(host, &meters)
        precondition(meters[0] > 0 && meters[3] > 0)
        precondition(drift_listen(host, samples, 48000))
        Thread.sleep(forTimeInterval: 0.2)
        precondition(drift_levels(host,&meters))
        precondition(drift_poll(host, &elapsed, &history, &pk, &positions))
        precondition(before == history && elapsed == 0)
        precondition(drift_listen(host,nil,0))
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let job = ExtensionJob()
        var plan = ExtensionPlan()
        plan.seconds = 600
        plan.preserve = false
        plan.marks = [SourceMark(0..<24000, event: false)]
        precondition(drift_play(host,true))
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.075) { job.cancel() }
        do {
            _ = try job.render(tracks[0], plan: plan, folder: scratch)
            preconditionFailure("Expected cancellation")
        } catch is CancellationError {}
        precondition(drift_poll(host, &elapsed, &history, &pk, &positions))
        let during = elapsed
        Thread.sleep(forTimeInterval: 0.15)
        precondition(drift_poll(host, &elapsed, &history, &pk, &positions))
        precondition(elapsed > during && during > 0)
        precondition(drift_play(host,false))
        precondition(!FileManager.default.fileExists(atPath: scratch.path))
        print("Live playback continued through offline extension cancellation.")
        print("Metering and monitor-only library preview passed.")
        print("Processed, matched original, dry and difference monitoring passed.")
        print("Core Audio, stop, capture, 24-bit stereo WAV and reimport passed for \(clip.count) frames.")
    }
}
