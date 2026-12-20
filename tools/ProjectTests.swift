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
                             min_wait: 2.75, max_wait: 44, wind: -0.3, mode: 1, mute: 1, solo: 1, seed: 5678)
        let demo = Track.initial(3, Clip.demo(3), demo: true)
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
        let p = opened.tracks[0].p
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
        try fm.removeItem(at: independent.tracks[0].clip.url!)
        do {
            _ = try Project.read(copy)
            fatalError("Broken package accepted")
        } catch {}
        print("Passed project round trip, move, overwrite, Save As, failed save recovery and missing media.")
    }
}
