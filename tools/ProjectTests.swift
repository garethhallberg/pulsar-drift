import AVFoundation
import Foundation

@main
struct ProjectTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("Drift test.wav")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!
        buf.frameLength = 44100
        for i in 0..<44100 { buf.floatChannelData![0][i] = sin(Float(i)*0.02) * 0.1 }
        do {
            let writer = try AVAudioFile(forWriting: original, settings: fmt.settings)
            try writer.write(from: buf)
        }
        let audio = try Clip.read(original)
        var lane = Track.initial(7, audio)
        lane.p = DriftParams(gain: 0.31, pan: -0.43, speed: 1.15, distance: 0.26,
                             min_wait: 2.75, max_wait: 44, wind: -0.3, mode: 1, mute: 1, solo: 1, seed: 5678, region: DriftRegion(start: 103, end: 14250, fade_in: 17, fade_out: 321, reverse: 1, crossfade: 480))
        let demo = Track.initial(3, Clip.demo(3), demo: true)
        let ten = Clip(name: "Ten seconds", samples: Array(repeating: audio.samples, count: 10).flatMap { $0 })
        var bed = Track.initial(0, ten)
        bed.plan.wrap = true
        bed.plan.marks = [SourceMark(0..<ten.count, event: false), SourceMark(96000..<144000, event: true)]
        let record = try ExtensionJob().render(bed, plan: bed.plan, folder: root)
        let extendedURL = root.appendingPathComponent(record.filename)
        let file = try AVAudioFile(forReading: extendedURL)
        precondition(file.length == 8_640_000 && file.fileFormat.commonFormat == .pcmFormatFloat32)
        let firstSecond = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000)!
        try file.read(into: firstSecond)
        for i in 0..<48000 { precondition(firstSecond.floatChannelData![0][i] == ten.samples[i*2]) }
        let package = root.appendingPathComponent("Extended.drift")
        _ = try Project(tracks: [bed], takes: [extendedURL], extensions: [record]).write(to: package)
        let restored = try Project.read(package)
        precondition(restored.tracks[0].plan == bed.plan && restored.extensions[0].plan == bed.plan)
        precondition(restored.takes[0].lastPathComponent == record.filename)
        let cancelled = ExtensionJob()
        cancelled.cancel()
        let unused = root.appendingPathComponent("cancelled")
        do {
            _ = try cancelled.render(bed, plan: bed.plan, folder: unused)
            preconditionFailure("Published a cancelled take")
        } catch is CancellationError {}
        precondition(!fm.fileExists(atPath: unused.path))
        print("Passed 10 s to 180 s stereo extension, opening, project settings and cancellation.")
        let batch = Session(startAudio: false, takesFolder: root.appendingPathComponent("Batch"))
        bed.plan.seconds = 12
        bed.plan.batch = true
        batch.tracks = [bed]
        batch.extend()
        let timeout = Date().addingTimeInterval(15)
        while batch.locked && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(batch.error == nil && batch.projectTakes.count == 4 && batch.extensionProgress == 1)
        precondition(batch.extensions.map { $0.plan.seed } == [74,73,72,71])
        precondition(batch.current?.plan.seed == 71 && batch.dirty)
        print("Passed four-take batch and seed tracking.")
        let editing = Session(startAudio: false)
        editing.tracks = [lane]
        editing.selected = lane.id
        editing.rename(lane.id, to: "  Dock  ")
        editing.duplicate(lane.id)
        precondition(editing.current?.name == "Dock copy" && editing.current?.region == lane.region)
        precondition(editing.current?.p.seed == lane.p.seed && editing.current?.p.gain == lane.p.gain)
        editing.editingWave = true
        editing.waveRange = 1000..<2000
        editing.cue = 1500
        editing.nudge(start: true, frames: -1)
        editing.nudge(start: false, frames: 1)
        precondition(editing.waveRange == 999..<2001 && editing.cue == nil)
        editing.nudge(start: true, frames: 2000)
        precondition(editing.waveRange == 1993..<2001)
        editing.apply(Region(300,900))
        precondition(editing.tracks[0].region == lane.region)
        let twins = root.appendingPathComponent("Copies.drift")
        _ = try Project(tracks: editing.tracks, selected: editing.selected).write(to: twins)
        let copies = try Project.read(twins)
        precondition(copies.tracks.map { $0.name } == ["Dock", "Dock copy"])
        precondition(copies.tracks[1].clip.name == lane.clip.name && copies.tracks[1].region == Region(300,900))
        print("Passed duplicate, independent crop, frame nudges and saved layer names.")
        let session = Session(startAudio: false)
        session.tracks = [lane]
        session.selected = 7
        session.apply(Region(1500,2200))
        precondition(session.canUndo && session.current?.region == Region(1500,2200))
        session.undoRegion()
        precondition(session.canRedo && session.current?.region == lane.region)
        session.redoRegion()
        session.extract(1550..<1660)
        precondition(session.tracks.count == 2 && session.current?.region == Region(1550,1660))
        precondition(session.tracks[0].region == Region(1500,2200))
        precondition(session.current?.clip.samples == audio.samples)
        session.selected = 7
        session.split(at: 1700)
        precondition(session.tracks.count == 3 && session.tracks[0].region.end == 1700)
        precondition(session.current?.region.start == 1700 && session.current?.region.end == 2200)
        let padded = Clip(name: "Test", samples: [Float](repeating: 0, count: 40) +
            [Float](repeating: 0.5, count: 40) + [Float](repeating: -0.5, count: 40) +
            [Float](repeating: 0, count: 40))
        precondition(padded.trimSilence(in: 0..<80, threshold: 0.01) == 20..<60)
        precondition(padded.trimSilence(in: 0..<20, threshold: 0.01) == nil)
        let cross = Clip(name: "Zero", samples: [Float](repeating: -0.1, count: 128) + [Float](repeating: 0.1, count: 128))
        precondition(cross.zeroCrossings(62..<125).lowerBound == 64)
        let left = audio.envelope(0..<audio.count)
        precondition(left.x < -0.9 && left.y > 0.9 && left.x == left.z)
        let repairs = Repairs(highPass: 70, notch: 50, edits: [
            Repair(1000..<3000, edgeMS: 10, db: -12),
            Repair(5000..<7000, edgeMS: 5, donor: 15000)
        ])
        func finishEdit() {
            let deadline = Date().addingTimeInterval(5)
            while session.locked && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(!session.locked && session.error == nil)
        }
        session.selected = 7
        session.repair(repairs)
        finishEdit()
        precondition(session.current?.repairs == repairs)
        let repaired = session.current!.output.samples
        precondition(repaired != audio.samples)
        session.undoRegion()
        finishEdit()
        precondition(session.current?.output.samples == audio.samples)
        session.redoRegion()
        finishEdit()
        precondition(session.current?.output.samples == repaired)
        lane.repairs = repairs
        lane.rendered = try repairs.render(audio)
        precondition(lane.output.samples == repaired)
        let bad = Repairs(edits: [Repair(1000..<3000, edgeMS: 10, donor: 1200)])
        do {
            _ = try bad.render(audio)
            fatalError("Overlapping donor accepted")
        } catch {}
        let scene = Project(tracks: [lane, demo], selected: 7, wind: 0.36, monitor: 0.25, takes: [original])
        let exportURL = root.appendingPathComponent("Render.wav")
        for (rate, bits) in [(24000,16),(44100,24),(48000,32),(96000,24)] {
            var opts = ExportOptions(scope: .selection, rate: rate, bits: bits)
            opts.normalise = true
            opts.target = -3
            let bounce = Bounce(tracks: [lane], selected: 7, selection: 1000..<12500, wind: 0.5, options: opts)
            let peak = try bounce.write(to: exportURL)
            let file = try AVAudioFile(forReading: exportURL)
            precondition(file.length == Int64((11500.0 / Double(lane.p.speed) * Double(rate) / 48000).rounded()))
            precondition(abs(peak - 0.70795) < 0.001)
            let data = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length))!
            try file.read(into: data)
            let actual = (0..<Int(data.frameLength)).map { abs(data.floatChannelData![0][$0]) }.max()!
            precondition(abs(actual-peak)<0.001)
        }
        var raw = ExportOptions(scope: .selection, bits: 32)
        raw.processed = false
        _ = try Bounce(tracks: [lane], selected: 7, selection: 1000..<2000, wind: 0.5, options: raw).write(to: exportURL)
        let bypass = try Clip.read(exportURL)
        raw.processed = true
        _ = try Bounce(tracks: [lane], selected: 7, selection: 1000..<2000, wind: 0.5, options: raw).write(to: exportURL)
        let processed = try Clip.read(exportURL)
        precondition(bypass.samples != processed.samples && bypass.count == processed.count)
        var options = ExportOptions(scope: .layer)
        options.bakeLoop = true
        _ = try Bounce(tracks: [lane], selected: 7, selection: nil, wind: 0.5, options: options).write(to: exportURL)
        let cycle = try AVAudioFile(forReading: exportURL)
        precondition(cycle.length == Int64((Double(lane.region.length-480)/Double(lane.p.speed)).rounded()))
        options.scope = .scene
        options.duration = 180
        _ = try Bounce(tracks: [demo], selected: 3, selection: nil, wind: 0.5, options: options).write(to: exportURL)
        let full = try AVAudioFile(forReading: exportURL)
        precondition(full.length == 8640000)
        var hot = demo
        hot.clip = Clip(name: "Over", samples: [Float](repeating: 1.5, count: 9600))
        options.scope = .layer
        options.bakeLoop = false
        do {
            _ = try Bounce(tracks: [hot], selected: 3, selection: nil, wind: 0.5, options: options).write(to: exportURL)
            fatalError("Integer clipping accepted")
        } catch let error as DriftError { precondition(error.message.contains("clipping")) }
        let intact = try AVAudioFile(forReading: exportURL)
        precondition(intact.length == 8640000)
        var item = Sample(name: "Dock / boats", location: "Hull", tags: "diesel, water", favourite: true)
        item.peaks = [0.1,0.9]
        let libraryFile = root.appendingPathComponent(item.url.lastPathComponent)
        try fm.copyItem(at: original, to: libraryFile)
        try item.store(in: root)
        let items = Sample.load(in: root)
        precondition(items.count == 1 && items[0].name == item.name && items[0].favourite && items[0].peaks == item.peaks)
        print("Passed library storage, split, silence and zero crossings.")
        print("Passed selection, layer loop, scene, normalisation, clipping and four WAV rates.")
        let first = root.appendingPathComponent("Quay.drift")
        _ = try scene.write(to: first)
        try fm.removeItem(at: original)
        let url = root.appendingPathComponent("Moved.drift")
        try fm.moveItem(at: first, to: url)
        var opened = try Project.read(url)
        precondition(opened.selected == 7 && opened.wind == 0.36 && opened.monitor == 0.25)
        precondition(opened.tracks.map(\.id) == [7,3])
        precondition(opened.tracks[0].clip.samples == audio.samples && opened.tracks[1].clip.samples == demo.clip.samples)
        precondition(opened.tracks[0].clip.name == audio.name)
        precondition(opened.tracks[0].output.samples == repaired && opened.tracks[0].repairs == repairs)
        let p = opened.tracks[0].p
        precondition(opened.tracks[0].region == lane.region)
        precondition(opened.tracks[1].region == Region(0,demo.clip.count))
        precondition(!Region(-1,9).valid(128) && !Region(2,9).valid(128))
        precondition(p.seed == 5678 && p.mute == 1 && p.solo == 1 && p.mode == 1 && p.wind == -0.3)
        precondition(p.pan == -0.43 && p.gain == 0.31 && p.speed == 1.15 && p.distance == 0.26 && p.min_wait == 2.75 && p.max_wait == 44)
        let take = try Clip.read(opened.takes[0])
        precondition(take.samples == audio.samples)
        opened.wind = 0.75
        let saved = try opened.write(to: url)
        let copy = root.appendingPathComponent("Copy.drift")
        _ = try saved.write(to: copy)
        do {
            _ = try scene.write(to: url)
            fatalError("Missing source accepted")
        } catch {}
        let afterFailure = try Project.read(url)
        precondition(afterFailure.wind == 0.75)
        try fm.removeItem(at: url)
        let independent = try Project.read(copy)
        precondition(independent.tracks[0].clip.samples == audio.samples)
        let json = copy.appendingPathComponent("Project.json")
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as! [String:Any]
        legacy["version"] = 3
        var layers = legacy["layers"] as! [[String:Any]]
        for i in layers.indices {
            var region = layers[i]["region"] as! [String:Any]
            region.removeValue(forKey: "crossfade")
            layers[i]["region"] = region
        }
        legacy["layers"] = layers
        try JSONSerialization.data(withJSONObject: legacy).write(to: json)
        let v3 = try Project.read(copy)
        precondition(v3.tracks[0].region.overlap == 2400 && v3.tracks[0].output.samples == repaired)
        legacy["version"] = 2
        for i in layers.indices { layers[i]["repairs"] = nil }
        legacy["layers"] = layers
        try JSONSerialization.data(withJSONObject: legacy).write(to: json)
        let v2 = try Project.read(copy)
        precondition(v2.tracks[0].output.samples == audio.samples && v2.tracks[0].region == v3.tracks[0].region)
        legacy["version"] = 1
        for i in layers.indices { layers[i]["region"] = nil }
        legacy["layers"] = layers
        try JSONSerialization.data(withJSONObject: legacy).write(to: json)
        let oldScene = try Project.read(copy)
        precondition(oldScene.tracks[0].region == Region(0, audio.count))
        try fm.removeItem(at: independent.tracks[0].clip.url!)
        do {
            _ = try Project.read(copy)
            fatalError("Broken package accepted")
        } catch {}
        print("Passed repair undo/redo, legacy formats, project round trip, move, overwrite, Save As, failed save recovery and missing media.")
    }
}
