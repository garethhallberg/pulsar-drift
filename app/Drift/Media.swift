import AVFoundation
import Foundation

struct DriftError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Clip {
    let name: String
    let samples: [Float]
    let peaks: [Float]
    // Min/max stereo envelopes for the editor. Only the two partial edge
    // blocks of a display column ever need a sample-by-sample scan.
    private let envelopes: [SIMD4<Float>]
    let displayScale: Float
    private static let block = 128
    private static func envelope(_ samples: [Float], _ frames: Range<Int>) -> SIMD4<Float> {
        var v = SIMD4<Float>(repeating: 0)
        for i in frames {
            let l = samples[2*i], r = samples[2*i+1]
            v = SIMD4(min(v.x,l), max(v.y,l), min(v.z,r), max(v.w,r))
        }
        return v
    }
    func envelope(_ frames: Range<Int>) -> SIMD4<Float> {
        let b = Self.block
        let start = frames.lowerBound, end = frames.upperBound
        let first = (start+b-1)/b, last = end/b
        if first >= last { return Self.envelope(samples, frames) / displayScale }
        var v = Self.envelope(samples,start..<first*b)
        for i in first..<last {
            let x = envelopes[i]
            v = SIMD4(min(v.x,x.x), max(v.y,x.y), min(v.z,x.z), max(v.w,x.w))
        }
        let x = Self.envelope(samples,last*b..<end)
        return SIMD4(min(v.x,x.x), max(v.y,x.y), min(v.z,x.z), max(v.w,x.w)) / displayScale
    }
    var url: URL?
    var count: Int { samples.count / 2 }

    init(name: String, samples: [Float], url: URL? = nil) {
        self.name = name
        self.samples = samples
        self.url = url
        let step = max(2, samples.count / 900)
        var bins = [Float]()
        for i in stride(from: 0, to: samples.count, by: step) {
            var peak: Float = 0
            for x in samples[i..<min(samples.count, i+step)] { peak = max(peak, abs(x)) }
            bins.append(peak)
        }
        let scale = max(0.001, bins.max() ?? 1)
        displayScale = scale
        let n = samples.count / 2
        envelopes = stride(from: 0, to: n, by: Self.block).map {
            Self.envelope(samples, $0..<min(n,$0+Self.block))
        }
        peaks = bins.map { $0 / scale }
    }

    static func demo(_ i: Int) -> Clip {
        let n = [17, 23, 13, 5][i] * 48000
        var data = [Float](repeating: 0, count: n*2)
        _ = drift_demo(UInt32(i), &data, UInt32(n))
        return Clip(name: ["Water against the quay","Distant diesel","Wind in the rigging","Ship’s horn"][i], samples: data)
    }

    static func read(_ url: URL, name: String? = nil) throws -> Clip {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let seconds = Double(file.length) / format.sampleRate
        guard (1...2).contains(format.channelCount), seconds > 0, seconds <= 600,
              let target = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: format.channelCount),
              let converter = AVAudioConverter(from: format, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 16384)
        else { throw DriftError("Choose a mono or stereo recording up to ten minutes long.") }
        var data = [Float]()
        data.reserveCapacity(Int(seconds * 96000))
        var failure: Error?
        while true {
            var error: NSError?
            let result = converter.convert(to: output, error: &error) { requested, status in
                do {
                    let remaining = file.length - file.framePosition
                    guard remaining > 0 else { status.pointee = .endOfStream; return nil }
                    try file.read(into: input, frameCount: min(input.frameCapacity, requested, UInt32(clamping: remaining)))
                    if input.frameLength > 0 {
                        status.pointee = .haveData
                        return input
                    }
                } catch { failure = error }
                status.pointee = .endOfStream
                return nil
            }
            if let failure { throw failure }
            if let error { throw error }
            guard result != .error, let channels = output.floatChannelData else { throw DriftError("Audio conversion failed.") }
            let right = Int(format.channelCount)-1
            for i in 0..<Int(output.frameLength) {
                let l = channels[0][i], r = channels[right][i]
                guard l.isFinite, r.isFinite else { throw DriftError("Invalid audio samples.") }
                data.append(l)
                data.append(r)
            }
            if result == .endOfStream || output.frameLength == 0 { break }
        }
        guard data.count >= 16 else { throw DriftError("No usable audio in this file.") }
        return Clip(name: name ?? url.deletingPathExtension().lastPathComponent, samples: data, url: url)
    }
}

final class Capture: @unchecked Sendable {
    private let token: OpaquePointer
    let frames: UInt32
    init?(_ host: OpaquePointer, seconds: Int) {
        var n: UInt32 = 0
        guard let t = drift_capture(host, UInt32(seconds), &n) else { return nil }
        token = t
        frames = n
    }

    // Called once by the background writer. Copy before any disk work.
    func save(in folder: URL) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let channels = buffer.floatChannelData!
        guard drift_read(token, channels[0], channels[1], frames) else {
            throw DriftError("The capture expired before it could be copied. Try again.")
        }
        var over = false
        for i in 0..<Int(frames) where abs(channels[0][i]) > 1 || abs(channels[1][i]) > 1 {
            over = true
            break
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: over ? 32 : 24,
            AVLinearPCMIsFloatKey: over, AVLinearPCMIsBigEndianKey: false
        ]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = UUID().uuidString.prefix(8)
        let name = String(format: "Drift %.2fs ", Double(frames)/48000) + suffix + (over ? " float" : "")
        let url = folder.appendingPathComponent(name + ".wav")
        let temp = folder.appendingPathComponent("." + name + ".wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            let file = try AVAudioFile(forWriting: temp, settings: settings)
            try file.write(from: buffer)
        }
        guard try AVAudioFile(forReading: temp).length == frames else { throw DriftError("Unexpected WAV length.") }
        try FileManager.default.moveItem(at: temp, to: url)
        return url
    }
}

extension Clip {
    func trimSilence(in range: Range<Int>, threshold: Float) -> Range<Int>? {
        func audible(_ i: Int) -> Bool {
            max(abs(samples[i*2]),abs(samples[i*2+1])) >= threshold
        }
        guard let start = range.first(where: audible), let end = range.last(where: audible) else { return nil }
        let lower = max(range.lowerBound, min(start,range.upperBound-8))
        return lower..<max(end+1,lower+8)
    }

    // Keep channels locked. Prefer crossings with little energy on either side.
    func zeroCrossings(_ range: Range<Int>) -> Range<Int> {
        func nearest(_ frame: Int, minFrame: Int, maxFrame: Int) -> Int {
            let lo = max(1,minFrame,frame-480), hi = min(count-1,maxFrame,frame+480)
            guard lo <= hi else { return frame }
            var best = frame
            var score = Float.infinity
            for i in lo...hi {
                let a = samples[2*i-2], b = samples[2*i-1], c = samples[2*i], d = samples[2*i+1]
                guard (a+b)*(c+d) <= 0 else { continue }
                let cost = (abs(a)+abs(b)+abs(c)+abs(d))/displayScale + Float(abs(i-frame))/480
                if cost < score { best = i; score = cost }
            }
            return best
        }
        let start = nearest(range.lowerBound, minFrame: 0, maxFrame: range.upperBound-8)
        return start..<nearest(range.upperBound, minFrame: start+8, maxFrame: count)
    }
}
