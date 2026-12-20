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
                             min_wait: 2.75, max_wait: 44, wind: -0.3, mode: 1, mute: 1, solo: 1, seed: 5678, region: DriftRegion(start: 103, end: 14250, fade_in: 17, fade_out: 321, reverse: 1))
        let demo = Track.initial(3, Clip.demo(3), demo: true)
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
        legacy["version"] = 2
        var layers = legacy["layers"] as! [[String:Any]]
        for i in layers.indices { layers[i]["repairs"] = nil }
        legacy["layers"] = layers
        try JSONSerialization.data(withJSONObject: legacy).write(to: json)
        let v2 = try Project.read(copy)
        precondition(v2.tracks[0].output.samples == audio.samples && v2.tracks[0].region == lane.region)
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
