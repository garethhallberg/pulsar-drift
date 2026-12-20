import AVFoundation
import Foundation

enum ExportScope: String, CaseIterable {
    case selection = "Selection", layer = "Layer", scene = "Scene"
}

struct ExportOptions {
    var scope: ExportScope = .layer
    var rate = 48000
    var bits = 24
    var duration = 180.0
    var processed = true
    var bakeLoop = false
    var normalise = false
    var target = -1.0
}

struct Bounce {
    let tracks: [Track]
    let selected: Int
    let selection: Range<Int>?
    let wind: Float
    let options: ExportOptions

    // This handle and all conversion buffers live on the export worker.
    func write(to url: URL) throws -> Float {
        let o = options
        guard [24000,44100,48000,96000].contains(o.rate), [16,24,32].contains(o.bits),
              (-24...0).contains(o.target), !tracks.isEmpty,
              let render = drift_render_new(wind) else { throw DriftError("Invalid export settings.") }
        defer { drift_render_free(render) }
        let scene = o.scope == .scene
        var seconds = o.duration
        let layers = tracks.filter { scene || $0.id == selected }
        guard !layers.isEmpty else { throw DriftError("Select a layer to export.") }
        for t in layers {
            var p = t.p
            let audio = o.processed ? t.output : t.clip
            if !scene {
                var r = t.region
                if o.scope == .selection {
                    guard let selection else { throw DriftError("Mark the selection first.") }
                    r = r.selecting(selection)
                }
                guard r.valid(audio.count) else { throw DriftError("Invalid selection.") }
                p.region = r.native
                seconds = Double(r.length - (o.bakeLoop ? r.overlap : 0)) / (48000 * Double(p.speed))
            }
            guard drift_render_add(render, UInt32(t.id), p, audio.samples, UInt32(audio.count)) else {
                throw DriftError("Couldn’t prepare " + t.clip.name)
            }
        }
        guard seconds.isFinite, seconds > 0, seconds <= 600 else {
            throw DriftError("Choose a duration up to ten minutes or shorten the source region.")
        }
        let count = max(1,Int((seconds * Double(o.rate)).rounded()))
        let sourceCount = max(1,Int((seconds * 48000).rounded()))
        let source = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let target = AVAudioFormat(standardFormatWithSampleRate: Double(o.rate), channels: 2)!
        guard let pcm = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: UInt32(count)),
              let converter = AVAudioConverter(from: source, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 16384),
              let block = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 16384) else {
            throw DriftError("Couldn’t allocate the export buffers.")
        }
        var supplied = 0
        var written = 0
        var peak: Float = 0
        let output = pcm.floatChannelData!
        pcm.frameLength = UInt32(count)
        while written < count {
            var error: NSError?
            var failed = false
            let status = converter.convert(to: block, error: &error) { requested, state in
                let n = min(Int(requested),Int(input.frameCapacity))
                let valid = min(n, sourceCount - supplied)
                let ch = input.floatChannelData!
                input.frameLength = UInt32(n)
                if valid > 0 {
                    guard drift_render_block(render, scene ? -1 : Int32(selected), o.bakeLoop,
                                             ch[0], ch[1], UInt32(valid)) else {
                        failed = true
                        state.pointee = .endOfStream
                        return nil
                    }
                    supplied += valid
                }
                // Supply converter lookahead without extending the published duration.
                for c in 0..<2 where valid < n { (ch[c]+valid).update(repeating: 0, count: n-valid) }
                state.pointee = .haveData
                return input
            }
            if let error { throw error }
            guard !failed, status != .error, block.frameLength > 0 else { throw DriftError("Audio conversion stopped early.") }
            let size = min(count-written,Int(block.frameLength))
            for c in 0..<2 {
                let channel = block.floatChannelData![c]
                for i in 0..<size {
                    let sample = channel[i]
                    guard sample.isFinite else { throw DriftError("Invalid audio in render.") }
                    peak = max(peak,abs(sample))
                    output[c][written+i] = sample
                }
            }
            written += size
        }
        if o.normalise && peak > 0 {
            let level = Float(pow(10, o.target/20))
            let gain = level / peak
            for c in 0..<2 { for i in 0..<count { output[c][i] *= gain } }
            peak = level
        }
        if peak > 1 && o.bits != 32 {
            throw DriftError(String(format: "Peak is +%.2f dBFS. Enable peak normalisation or choose 32-bit float to avoid clipping.", 20*log10(peak)))
        }
        let fm = FileManager.default
        let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? fm.removeItem(at: staging) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: o.rate,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: o.bits,
            AVLinearPCMIsFloatKey: o.bits == 32, AVLinearPCMIsBigEndianKey: false
        ]
        do {
            let writer = try AVAudioFile(forWriting: staging, settings: settings)
            try writer.write(from: pcm)
        }
        let file = try AVAudioFile(forReading: staging)
        guard file.length == count, file.fileFormat.sampleRate == Double(o.rate),
              file.fileFormat.streamDescription.pointee.mBitsPerChannel == o.bits else {
            throw DriftError("The WAV failed validation.")
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: staging)
        } else { try fm.moveItem(at: staging, to: url) }
        return peak
    }
}

struct Sample: Identifiable, Codable {
    var id = UUID()
    var name: String
    var location = ""
    var tags = ""
    var date = Date()
    var favourite = false
    var peaks = [Float]()
    var seconds = 0.0
    static var folder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pulsar Drift/Samples")
    }
    private var basename: String {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return String(safe.unicodeScalars.prefix(40)) + " - " + id.uuidString
    }
    var url: URL { Self.folder.appendingPathComponent(basename + ".wav") }
    var metadata: URL { url.deletingPathExtension().appendingPathExtension("json") }

    func store(in directory: URL = Sample.folder) throws {
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(metadata.lastPathComponent), options: .atomic)
    }
    static func load(in folder: URL = Sample.folder) -> [Sample] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url -> Sample? in
            guard let sample = try? JSONDecoder().decode(Sample.self, from: Data(contentsOf: url)),
                  sample.metadata.lastPathComponent == url.lastPathComponent,
                  FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("wav").path) else { return nil }
            return sample
        }.sorted { $0.date > $1.date }
    }
}
