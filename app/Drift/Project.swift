import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let driftProject = UTType(exportedAs: "com.sunkisland.pulsardrift.project", conformingTo: .package)
}

struct Region: Codable, Equatable {
    var start: Int
    var end: Int
    var fadeIn = 0
    var fadeOut = 0
    var reverse = false
    // Older projects used a fixed 50 ms overlap capped at a quarter of the clip.
    var crossfade: Int?
    var overlap: Int { min(length/4, crossfade ?? 2400) }
    static func == (a: Region, b: Region) -> Bool {
        a.start == b.start && a.end == b.end && a.fadeIn == b.fadeIn && a.fadeOut == b.fadeOut &&
        a.reverse == b.reverse && a.overlap == b.overlap
    }
    var length: Int { end - start }

    init(_ start: Int, _ end: Int) { self.start = start; self.end = end }
    init(_ value: DriftRegion, frames: Int) {
        start = Int(value.start)
        end = value.end == 0 ? frames : Int(value.end)
        fadeIn = Int(value.fade_in)
        fadeOut = Int(value.fade_out)
        reverse = value.reverse != 0
        if value.end != 0 { crossfade = Int(value.crossfade) }
    }
    func valid(_ frames: Int) -> Bool {
        start >= 0 && end <= frames && end > start && length >= 8 &&
            (0...48000).contains(crossfade ?? 0) && (0...length).contains(fadeIn) && (0...length).contains(fadeOut)
    }
    var native: DriftRegion {
        DriftRegion(start: UInt32(start), end: UInt32(end), fade_in: UInt32(fadeIn),
                    fade_out: UInt32(fadeOut), reverse: reverse ? 1 : 0, crossfade: UInt32(overlap))
    }
    func selecting(_ range: Range<Int>) -> Region {
        var r = Region(range.lowerBound, range.upperBound)
        r.fadeIn = min(fadeIn, r.length)
        r.fadeOut = min(fadeOut, r.length)
        r.reverse = reverse
        r.crossfade = crossfade
        return r
    }
}

// Keep the disk schema independent of C struct packing and the live audio host.
private struct Layer: Codable {
    let id: Int
    let name, media: String
    let label: String?
    let frames: Int
    let region: Region?
    let repairs: Repairs?
    let plan: ExtensionPlan?
    let gain, pan, speed, distance, minWait, maxWait, wind: Float
    let mode, mute, solo, seed: UInt32

    init(_ t: Track, media: String) {
        id = t.id
        name = t.clip.name
        label = t.label
        self.media = media
        frames = t.clip.count
        region = t.region
        plan = t.plan
        repairs = t.repairs.isEmpty ? nil : t.repairs
        let p = t.p
        gain = p.gain
        pan = p.pan
        speed = p.speed
        distance = p.distance
        minWait = p.min_wait
        maxWait = p.max_wait
        wind = p.wind
        mode = p.mode
        mute = p.mute
        solo = p.solo
        seed = p.seed
    }

    func parameters() throws -> DriftParams {
        guard plan?.valid(frames: frames) != false, region?.valid(frames) != false, (0..<8).contains(id), (8...28_800_000).contains(frames),
              (0...1.5).contains(gain), (-1...1).contains(pan), (0.25...2).contains(speed),
              (0...1).contains(distance), (-1...1).contains(wind),
              minWait >= 0, minWait <= 119, maxWait >= 0.1, minWait < maxWait, maxWait <= 120,
              mode <= 2, mute <= 1, solo <= 1 else {
            throw DriftError("Invalid layer settings for \(name).")
        }
        return DriftParams(gain: gain, pan: pan, speed: speed, distance: distance,
                           min_wait: minWait, max_wait: maxWait, wind: wind,
                           mode: mode, mute: mute, solo: solo, seed: seed, region: region?.native ?? DriftRegion())
    }
}

private struct Manifest: Codable {
    let version: Int
    let layers: [Layer]
    let selected: Int
    let wind, monitor: Float
    let takes: [String]
    let extensions: [ExtensionRecord]?
}

struct Project {
    var tracks: [Track] = []
    var selected = 0
    var wind: Float = 0.5
    var monitor: Float = 0.5
    var takes: [URL] = []
    var extensions: [ExtensionRecord] = []

    private static func file(_ name: String, in directory: URL) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else {
            throw DriftError("Invalid name in Drift project.")
        }
        let url = directory.appendingPathComponent(name)
        guard try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
              url.resolvingSymlinksInPath().deletingLastPathComponent().path == directory.resolvingSymlinksInPath().path,
              try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw DriftError("Missing or invalid project file \(name).")
        }
        return url
    }

    static func read(_ url: URL) throws -> Project {
        let manifest = try file("Project.json", in: url)
        let data = try Data(contentsOf: manifest)
        let m = try JSONDecoder().decode(Manifest.self, from: data)
        guard (1...5).contains(m.version) else { throw DriftError("Unsupported Drift project version \(m.version).") }
        guard m.layers.count <= 8, Set(m.layers.map(\.id)).count == m.layers.count,
              (0...1).contains(m.wind), (0...1).contains(m.monitor),
              m.layers.isEmpty || m.layers.contains(where: { $0.id == m.selected }),
              Set(m.takes).count == m.takes.count else { throw DriftError("Invalid Drift scene.") }
        let tracks = try m.layers.map { layer -> Track in
            let p = try layer.parameters()
            let media = try file(layer.media, in: url)
            let clip: Clip
            if media.pathExtension == "f32" {
                // Demo audio is embedded verbatim so future synth changes cannot alter it.
                let bytes = try Data(contentsOf: media, options: .mappedIfSafe)
                guard bytes.count == layer.frames * 8 else { throw DriftError("Incomplete demo audio.") }
                var samples = [Float](repeating: 0, count: layer.frames * 2)
                _ = samples.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
                guard samples.allSatisfy({ $0.isFinite }) else { throw DriftError("Invalid demo audio.") }
                clip = Clip(name: layer.name, samples: samples)
            } else {
                clip = try Clip.read(media, name: layer.name)
                guard clip.count == layer.frames else { throw DriftError("Unexpected length for \(layer.name).") }
            }
            let settings = layer.repairs ?? Repairs()
            return Track(id: layer.id, clip: clip, p: p, repairs: settings, rendered: try settings.render(clip), plan: layer.plan ?? ExtensionPlan(), label: layer.label)
        }
        let takes = try m.takes.map { try file($0, in: url) }
        return Project(tracks: tracks, selected: m.selected, wind: m.wind, monitor: m.monitor, takes: takes, extensions: m.extensions ?? [])
    }

    // Stage next to the destination. A failed encode, copy or validation leaves
    // the existing package in place, including when saving over an open project.
    func write(to url: URL) throws -> Project {
        let fm = FileManager.default
        guard url.pathExtension.lowercased() == "drift" else { throw DriftError("Choose a .drift project name.") }
        let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).drift", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: staging.path) { try? fm.removeItem(at: staging) } }
        let layers = try tracks.map { t -> Layer in
            let filename = "Layer-\(t.id)." + (t.clip.url?.pathExtension ?? "f32")
            let dest = staging.appendingPathComponent(filename)
            if let original = t.clip.url {
                try fm.copyItem(at: original.resolvingSymlinksInPath(), to: dest)
            } else {
                try t.clip.samples.withUnsafeBytes { try Data($0).write(to: dest) }
            }
            return Layer(t, media: filename)
        }
        let names = try takes.map { take in
            let name = take.lastPathComponent
            guard name.hasPrefix("Drift "), take.pathExtension == "wav" else { throw DriftError("Invalid take name.") }
            try fm.copyItem(at: take, to: staging.appendingPathComponent(name))
            return name
        }
        let m = Manifest(version: 5, layers: layers, selected: selected, wind: wind, monitor: monitor, takes: names, extensions: extensions)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(m).write(to: staging.appendingPathComponent("Project.json"))
        let checked = try Self.read(staging)
        guard zip(tracks, checked.tracks).allSatisfy({ $0.clip.samples == $1.clip.samples }) else {
            throw DriftError("Source audio has changed since import. The project was not overwritten.")
        }
        if fm.fileExists(atPath: url.path) {
            _ = try Self.file("Project.json", in: url)
            _ = try fm.replaceItemAt(url, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: url)
        }
        var result = checked
        for i in result.tracks.indices {
            if let source = result.tracks[i].clip.url {
                result.tracks[i].clip.url = url.appendingPathComponent(source.lastPathComponent)
            }
        }
        result.takes = names.map { url.appendingPathComponent($0) }
        return result
    }
}
