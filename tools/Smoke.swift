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
        print("Core Audio, stop, capture, 24-bit stereo WAV and reimport passed for \(clip.count) frames.")
    }
}
