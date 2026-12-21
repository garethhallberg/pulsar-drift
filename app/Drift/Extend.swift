import AVFoundation
import Foundation

struct SourceMark: Codable, Equatable, Hashable {
    let start: Int
    let end: Int
    let event: Bool
    init(_ range: Range<Int>, event: Bool) {
        start = range.lowerBound
        end = range.upperBound
        self.event = event
    }
    var range: Range<Int> { start..<end }
    func valid(frames: Int) -> Bool {
        start >= 0 && end > start && end <= frames && end-start >= (event ? 480 : 24000)
    }
}

struct ExtensionPlan: Codable, Equatable {
    var marks = [SourceMark]()
    var seconds = 180
    var seed: UInt32 = 71
    var preserve = true
    var wrap = false
    var minWait: Float = 12
    var maxWait: Float = 40
    var level: Float = 3
    var pan: Float = 0.08
    var speed: Float = 0
    var batch = false

    func valid(frames: Int) -> Bool {
        (1...600).contains(seconds) && marks.count <= 256 && marks.allSatisfy { $0.valid(frames: frames) } &&
        (0...299).contains(minWait) && (1...300).contains(maxWait) && minWait < maxWait &&
        (0...12).contains(level) && (0...1).contains(pan) && (0...0.1).contains(speed)
    }
}

struct ExtensionRecord: Codable {
    let source: String
    let lane: Int
    let region: Region
    let repairs: Repairs
    let plan: ExtensionPlan
    let algorithm: Int
    let filename: String
}

// This object lives until the worker and main-thread progress poll have both finished.
final class ExtensionJob: @unchecked Sendable {
    private let handle = drift_job_new()!
    deinit { drift_job_free(handle) }
    func cancel() { drift_job_cancel(handle) }
    var progress: Double { Double(drift_job_progress(handle))/100 }
    var cancelled: Bool { drift_job_cancelled(handle) }

    func render(_ track: Track, plan: ExtensionPlan, folder: URL) throws -> ExtensionRecord {
        let clip = track.output
        let region = track.region
        guard plan.valid(frames: clip.count), region.valid(clip.count),
              plan.marks.contains(where: { !$0.event }) else {
            throw DriftError("Mark at least half a second of steady background.")
        }
        guard plan.marks.allSatisfy({ $0.start >= region.start && $0.end <= region.end }) else {
            throw DriftError("Marks must be inside the playback region. Reset the trim or remove marks outside it.")
        }
        let p = DriftPlan(start: UInt32(region.start), end: UInt32(region.end), seed: plan.seed,
                          preserve: plan.preserve ? 1 : 0, wrap: plan.wrap ? 1 : 0,
                          min_wait: plan.minWait, max_wait: plan.maxWait, db: plan.level, pan: plan.pan, rate: plan.speed)
        let marks = plan.marks.map { DriftMark(start: UInt32($0.start), end: UInt32($0.end), event: $0.event ? 1 : 0) }
        let frames = plan.seconds * 48000
        var samples = [Float](repeating: 0, count: frames * 2)
        let code = drift_extend(handle, clip.samples, UInt32(clip.count), &samples, UInt32(frames),
                                marks, UInt32(marks.count), p)
        switch code {
        case 0: break
        case 2: throw DriftError("No continuous half-second of background remains after excluding events.")
        case 3: throw DriftError("Keep at least 0.5 s of source and allow 0.5 s beyond it, or disable Preserve opening.")
        case 4: throw CancellationError()
        case 5: throw DriftError("A marked event crosses a transition. Leave 100 ms of clear background at the join or change the opening or loop setting.")
        default: throw DriftError("Invalid source marks or render settings.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "Drift Extend \(plan.seconds)s seed \(plan.seed) " + UUID().uuidString.prefix(8) + ".wav"
        let url = folder.appendingPathComponent(name)
        let temp = folder.appendingPathComponent("." + name)
        defer { try? fm.removeItem(at: temp) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32768) else {
            throw DriftError("Couldn’t prepare the WAV writer.")
        }
        do {
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let file = try AVAudioFile(forWriting: temp, settings: settings)
            let channels = buffer.floatChannelData!
            for start in stride(from: 0, to: frames, by: Int(buffer.frameCapacity)) {
                if cancelled { throw CancellationError() }
                let count = min(frames - start, Int(buffer.frameCapacity))
                buffer.frameLength = UInt32(count)
                for i in 0..<count {
                    channels[0][i] = samples[2*(start+i)]
                    channels[1][i] = samples[2*(start+i)+1]
                }
                try file.write(from: buffer)
            }
        }
        let check = try AVAudioFile(forReading: temp)
        guard check.length == frames, check.fileFormat.commonFormat == .pcmFormatFloat32, check.fileFormat.channelCount == 2, check.fileFormat.sampleRate == 48000 else {
            throw DriftError("Extended WAV failed validation.")
        }
        if cancelled { throw CancellationError() }
        try fm.moveItem(at: temp, to: url)
        return ExtensionRecord(source: clip.name, lane: track.id, region: region, repairs: track.repairs,
                               plan: plan, algorithm: 1, filename: name)
    }
}

extension Session {
    func setPlan(_ plan: ExtensionPlan) {
        guard let i = tracks.firstIndex(where: { $0.id == selected }), plan != tracks[i].plan,
              plan.valid(frames: tracks[i].clip.count) else { return }
        tracks[i].plan = plan
        dirty = true
    }

    func extend() {
        guard !locked, let track = current else { return }
        let context = projectID
        let total = track.plan.batch ? 4 : 1
        extensionStep = 1
        extensionTotal = total
        extensionProgress = 0
        renderTake(track, context: context, step: 1, total: total)
    }

    private func renderTake(_ track: Track, context: UUID, step: Int, total: Int) {
        let job = ExtensionJob()
        extensionJob = job
        extensionStep = step
        let destination = folder
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.extensionProgress = (Double(step-1) + job.progress) / Double(total)
        }
        RunLoop.main.add(timer, forMode: .common)
        DispatchQueue.global(qos: .userInitiated).async {
            var recipe = track.plan
            recipe.seed &+= UInt32(step-1)
            let result = Result { try job.render(track, plan: recipe, folder: destination) }
            DispatchQueue.main.async {
                timer.invalidate()
                guard self.projectID == context, self.extensionJob === job else { return }
                self.extensionJob = nil
                switch result {
                case .success(let record):
                    self.extensionProgress = Double(step) / Double(total)
                    let url = destination.appendingPathComponent(record.filename)
                    self.takes.insert(url, at: 0)
                    self.projectTakes.insert(url, at: 0)
                    self.extensions.insert(record, at: 0)
                    self.dirty = true
                    if step < total && !job.cancelled {
                        self.renderTake(track, context: context, step: step+1, total: total)
                    }
                case .failure(let error):
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                }
            }
        }
    }
}
