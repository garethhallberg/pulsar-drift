import Foundation

struct Repair: Codable, Hashable {
    let start: Int
    let end: Int
    let fade: Int
    let donor: Int?
    let db: Float

    init(_ selection: Range<Int>, edgeMS: Int, donor: Int? = nil, db: Float = 0) {
        start = selection.lowerBound
        end = selection.upperBound
        fade = min(edgeMS * 48, selection.count/2)
        self.donor = donor
        self.db = db
    }

    func native(frames: Int) throws -> DriftRepair {
        guard start >= 0, end <= frames, end > start, end-start >= 8,
              fade > 0, fade <= (end-start)/2, (-60...0).contains(db) else {
            throw DriftError("Invalid repair range.")
        }
        if let donor {
            guard donor >= 0, donor <= frames-(end-start),
                  donor >= end || donor+(end-start) <= start else {
                throw DriftError("Choose a separate clean stretch at least as long as the repair.")
            }
        }
        return DriftRepair(start: UInt32(start), end: UInt32(end), fade: UInt32(fade),
                           donor: donor.map { UInt32($0) } ?? UInt32.max, db: db)
    }
}

struct Repairs: Codable, Hashable {
    var highPass: Float = 0
    var notch: Float = 0
    var edits: [Repair] = []
    var isEmpty: Bool { highPass == 0 && notch == 0 && edits.isEmpty }

    func render(_ original: Clip) throws -> Clip? {
        guard !isEmpty else { return nil }
        let ops = try edits.map { try $0.native(frames: original.count) }
        var audio = [Float](repeating: 0, count: original.samples.count)
        guard drift_repair(original.samples, &audio, UInt32(original.count), ops,
                           UInt32(ops.count), highPass, notch) else {
            throw DriftError("Couldn’t apply the filter or repair settings.")
        }
        return Clip(name: original.name, samples: audio)
    }
}

struct WaveEdit: Equatable {
    var region: Region
    var repairs: Repairs
}

enum Listen: String, CaseIterable {
    case processed = "Processed"
    case original = "Original"
    case difference = "Difference"
}

extension Track {
    var output: Clip { rendered ?? clip }
    var waveform: WaveEdit { WaveEdit(region: region, repairs: repairs) }

    func matchingRatio(_ range: Range<Int>) -> Float {
        guard let rendered else { return 1 }
        return clip.samples.withUnsafeBufferPointer { dry in
            rendered.samples.withUnsafeBufferPointer { wet in
                let first = range.lowerBound * 2
                return drift_match(dry.baseAddress! + first, wet.baseAddress! + first, UInt32(range.count))
            }
        }
    }
}
