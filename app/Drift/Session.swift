import SwiftUI
import UniformTypeIdentifiers

struct Track: Identifiable {
    let id: Int
    var clip: Clip
    var p: DriftParams
    var repairs = Repairs()
    var rendered: Clip?
    var plan = ExtensionPlan()
    var label: String?
    var name: String { label ?? clip.name }
    var region: Region { Region(p.region, frames: clip.count) }
    static func initial(_ i: Int, _ clip: Clip, demo: Bool = false) -> Track {
        var params = DriftParams(gain: 0.55, pan: 0, speed: 1, distance: 0, min_wait: 8, max_wait: 22,
                                 wind: 0, mode: 0, mute: 0, solo: 0, seed: UInt32(71+i), region: DriftRegion())
        if demo {
            params.pan = [-0.38, -0.08, 0.48, 0.15][i]
            params.gain = [0.30, 0.69, 0.57, 0.64][i]
            params.wind = [0.6,0,1,0][i]
            params.distance = [0, 0.16, 0.10, 0.30][i]
            params.mode = i == 3 ? 1 : 0
        }
        return Track(id: i, clip: clip, p: params)
    }
}

struct WaveViewState {
    var selection: Range<Int>
    var offset: Int
    var span: Int
    var cue: Int?
}

final class Session: ObservableObject {
    var waveViews = [Int: WaveViewState]()
    @Published var cue: Int?
    var canNudge: Bool { editingWave && !playing && !locked && waveRange != nil && !showExport }

    func nudge(start: Bool, frames: Int) {
        guard canNudge, let r = waveRange, let track = current else { return }
        cue = nil
        if start {
            waveRange = min(max(0,r.lowerBound+frames),r.upperBound-8)..<r.upperBound
        } else {
            waveRange = r.lowerBound..<max(r.lowerBound+8,min(track.clip.count,r.upperBound+frames))
        }
    }

    func rename(_ id: Int, to value: String) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !locked, !name.isEmpty, let i = tracks.firstIndex(where: { $0.id == id }),
              tracks[i].name != name else { return }
        tracks[i].label = name
        dirty = true
    }

    func duplicate(_ id: Int) {
        guard !locked, !playing, let t = tracks.first(where: { $0.id == id }),
              let slot = (0..<8).first(where: { i in !tracks.contains { $0.id == i } }) else { return }
        let base = t.name + " copy"
        var name = base
        var number = 2
        while tracks.contains(where: { $0.name == name }) {
            name = base + " " + String(number)
            number += 1
        }
        let copy = Track(id: slot, clip: t.clip, p: t.p, repairs: t.repairs, rendered: t.rendered,
                         plan: t.plan, label: name)
        guard load(copy) else { return }
        tracks.append(copy)
        selected = slot
        dirty = true
    }

    @Published var extensionJob: ExtensionJob?
    @Published var extensions = [ExtensionRecord]()
    @Published var extensionStep = 0
    @Published var extensionTotal = 0
    @Published var extensionProgress = 0.0
    @Published var openExtend = false
    @Published var showExport = false
    @Published var exporting = false
    @Published var lastExport: URL?
    @Published var showLibrary = false
    @Published var library = [Sample]()
    @Published var listening: UUID?
    @Published var meters = [Float](repeating: 0, count: 8)
    @Published var waveRange: Range<Int>?
    private var listenRequest: UUID?
    @Published var tracks = [Track]()
    @Published var selected = 0
    @Published var editingWave = false
    @Published var listen: Listen = .processed
    @Published var levelMatch = false
    private var ratio: Float = 1
    @Published var audition: Region?
    private var previewSerial: UInt64 = 0
    private(set) var singlePass: UInt64?
    @Published var projectID = UUID()
    @Published private var past = [Int: [WaveEdit]]()
    @Published private var future = [Int: [WaveEdit]]()
    var current: Track? { tracks.first { $0.id == selected } }
    var canUndo: Bool { past[selected]?.isEmpty == false && !locked && !playing }
    var canRedo: Bool { future[selected]?.isEmpty == false && !locked && !playing }
    @Published var playing = false
    @Published var busy = false
    @Published var saving = false
    @Published var volume: Float = 0.5 { didSet { mix(); dirty = true } }
    @Published var wind: Float = 0.5 { didSet { mix(); dirty = true } }
    @Published var elapsed: UInt64 = 0
    @Published var history: UInt64 = 0
    @Published var peak: Float = 0
    @Published var positions = [UInt64](repeating: 0, count: 8)
    @Published var takes = [URL]()
    @Published var error: String?
    @Published var projectURL: URL?
    @Published var dirty = false
    @Published var projectTask: String?
    @Published var projectTakes = [URL]()
    var locked: Bool { extensionJob != nil || exporting || busy || saving || projectTask != nil }
    private var loadingDemo = false
    private var pendingURL: URL?
    private var host: OpaquePointer?
    private var timer: Timer?
    let folder: URL
    var ready: Bool { host != nil }
    var title: String { projectURL?.deletingPathExtension().lastPathComponent ?? defaultTitle }
    private var defaultTitle: String { tracks.isEmpty ? "New soundscape" : tracks.allSatisfy { $0.clip.url == nil } ? "Humber at dusk" : "Field session" }

    init(startAudio: Bool = true, takesFolder: URL? = nil) {
        folder = takesFolder ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Pulsar Drift/Takes")
        guard startAudio else { return }
        library = Sample.load()
        refresh()
        connect()
        demo(startup: true)
    }
    deinit { timer?.invalidate(); drift_close(host) }

    func connect() {
        timer?.invalidate()
        drift_close(host)
        listening = nil
        listenRequest = nil
        takePreview = nil
        singlePass = nil
        audition = nil
        playing = false
        history = 0
        elapsed = 0
        var message = [CChar](repeating: 0, count: 512)
        host = drift_open(&message)
        guard host != nil else { error = String(cString: message); return }
        mix()
        for track in tracks { _ = load(track) }
        let t = Timer(timeInterval: 1/24, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func poll() {
        var e: UInt64 = 0, h: UInt64 = 0, pk: Float = 0
        var pos = positions
        guard drift_poll(host, &e, &h, &pk, &pos) else {
            timer?.invalidate()
            error = "Audio output disconnected. Capture any remaining history before reconnecting."
            playing = false
            audition = nil
            return
        }
        if let token = singlePass, drift_finished_preview(host) == token {
            singlePass = nil
            audition = nil
            playing = false
        }
        var values = [Float](repeating: 0, count: 8)
        if !drift_levels(host, &values), listening != nil { listening = nil; if listenRequest == nil { takePreview = nil } }
        for i in values.indices where meters[i] > 0.0001 { values[i] = max(values[i], meters[i]*0.78) }
        if values != meters { meters = values }
        if h != history { history = h }
        if e != elapsed { elapsed = e }
        if peak != pk { peak = pk }
        if pos != positions { positions = pos }
    }
    @discardableResult func check(_ ok: Bool) -> Bool {
        if !ok { error = "The audio engine couldn’t accept this change. Try again or reconnect audio." }
        return ok
    }
    func toggle() {
        if editingWave && !playing {
            guard let t = current else { return }
            let selection = waveRange ?? (t.region.start..<t.region.end)
            if let frame = cue {
                let bounds = selection.contains(frame) ? selection :
                    ((t.region.start..<t.region.end).contains(frame) ? t.region.start..<t.region.end : 0..<t.clip.count)
                let range = t.region.reverse
                    ? bounds.lowerBound..<max(bounds.lowerBound+8,frame+1)
                    : min(bounds.upperBound-8,frame)..<bounds.upperBound
                preview(range, once: true, fromCue: true)
            } else {
                preview(selection, once: true)
            }
            return
        }
        if check(drift_play(host, !playing)) {
            singlePass = nil
            playing.toggle()
            audition = nil
        }
    }
    func compare(_ mode: Listen, matched: Bool) {
        listen = mode
        levelMatch = matched
        guard audition != nil else { return }
        let gains: (Float,Float)
        switch mode {
        case .processed: gains = (matched ? min(1,ratio) : 1, 0)
        case .original: gains = (0, matched ? min(1,1/ratio) : 1)
        case .difference: gains = (-1,1)
        }
        check(drift_compare(host, gains.0, gains.1))
    }

    func preview(_ range: Range<Int>, once: Bool = false, fromCue: Bool = false) {
        guard ready, !playing, !busy, projectTask == nil, let t = current else { return }
        if takePreview != nil || listening != nil { stopListening() }
        var r = t.region.selecting(range)
        if fromCue { r.fadeIn = 0 }
        guard r.valid(t.clip.count) else { return }
        func start(_ match: Float) {
            ratio = match
            // Match completion to this press even if Stop and Play arrive in one audio block.
            previewSerial += 1
            let accepted = once ? drift_preview_once(host, UInt32(t.id), r.native, previewSerial)
                                : drift_preview(host, UInt32(t.id), r.native)
            if check(accepted) {
                singlePass = once ? previewSerial : nil
                audition = r
                playing = true
                if t.rendered != nil { compare(listen, matched: levelMatch) }
            }
        }
        if t.rendered == nil { start(1); return }
        projectTask = "Measuring selection…"
        DispatchQueue.global(qos: .userInitiated).async {
            let match = t.matchingRatio(range)
            DispatchQueue.main.async {
                self.projectTask = nil
                start(match)
            }
        }
    }

    func apply(_ region: Region) {
        guard let t = current else { return }
        change(WaveEdit(region: region, repairs: t.repairs))
    }
    func repair(_ settings: Repairs) {
        guard let t = current else { return }
        change(WaveEdit(region: t.region, repairs: settings))
    }
    private enum Direction { case edit, undo, redo }
    private func change(_ next: WaveEdit, _ direction: Direction = .edit) {
        guard !playing, !locked, let t = current, t.waveform != next,
              next.region.valid(t.clip.count) else { return }
        func record() {
            switch direction {
            case .edit:
                past[t.id, default: []].append(t.waveform)
                future[t.id] = []
            case .undo:
                past[t.id]?.removeLast()
                future[t.id, default: []].append(t.waveform)
            case .redo:
                future[t.id]?.removeLast()
                past[t.id, default: []].append(t.waveform)
            }
            dirty = true
        }
        if t.repairs == next.repairs {
            edit(t.id) { $0.region = next.region.native }
            if current?.region == next.region { record() }
            return
        }
        projectTask = "Rendering repairs…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try next.repairs.render(t.clip) }
            DispatchQueue.main.async {
                self.projectTask = nil
                guard let index = self.tracks.firstIndex(where: { $0.id == t.id }) else { return }
                do {
                    var updated = t
                    updated.p.region = next.region.native
                    updated.repairs = next.repairs
                    updated.rendered = try result.get()
                    guard self.load(updated) else { return }
                    self.tracks[index] = updated
                    self.listen = .processed
                    record()
                } catch { self.error = error.localizedDescription }
            }
        }
    }
    func undoRegion() {
        if let previous = past[selected]?.last { change(previous, .undo) }
    }
    func redoRegion() {
        if let next = future[selected]?.last { change(next, .redo) }
    }
    func split(at frame: Int) {
        guard let t = current, !playing, !locked, tracks.count < 8,
              frame >= t.region.start+8, frame <= t.region.end-8 else { return }
        let right = frame..<t.region.end
        let left = t.region.start..<frame
        extract(right)
        guard selected != t.id else { return }
        let newID = selected
        selected = t.id
        apply(t.region.selecting(left))
        selected = newID
    }

    func extract(_ range: Range<Int>) {
        guard !playing, !locked, let t = current,
              let slot = (0..<8).first(where: { i in !tracks.contains { $0.id == i } }) else { return }
        let r = t.region.selecting(range)
        guard r.valid(t.clip.count) else { return }
        var p = t.p
        p.region = r.native
        p.mode = 0
        p.mute = 0
        p.solo = 0
        let layer = Track(id: slot, clip: t.clip, p: p, repairs: t.repairs, rendered: t.rendered, label: t.name + " selection")
        guard load(layer) else { return }
        tracks.append(layer)
        selected = slot
        dirty = true
    }

    private func mix() { if ready { check(drift_mix(host,volume,wind)) } }
    func edit(_ id: Int, _ change: (inout DriftParams) -> Void) {
        guard audition == nil, let index = tracks.firstIndex(where: {$0.id == id}) else { return }
        var p = tracks[index].p
        change(&p)
        if !ready || check(drift_edit(host,UInt32(id),p)) { tracks[index].p = p; dirty = true }
    }
    private func load(_ track: Track) -> Bool {
        guard ready else { return true }
        if let processed = track.rendered {
            return check(drift_load_pair(host, UInt32(track.id), track.p, processed.samples,
                                         track.clip.samples, UInt32(track.clip.count)))
        }
        return check(drift_load(host,UInt32(track.id),track.p,track.clip.samples,UInt32(track.clip.count)))
    }
    func remove(_ id: Int) {
        guard audition == nil else { return }
        if !ready || check(drift_load(host,UInt32(id),DriftParams(),nil,0)) {
            dirty = true
            waveViews[id] = nil
            past[id] = nil
            future[id] = nil
            tracks.removeAll { $0.id == id }
            if selected == id { selected = tracks.first?.id ?? 0 }
            if tracks.isEmpty { editingWave = false }
            if tracks.isEmpty && playing { toggle() }
        }
    }
    func demo(startup: Bool = false) {
        loadingDemo = true
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let scene = (0..<4).map { Track.initial($0, Clip.demo($0), demo: true) }
            DispatchQueue.main.async {
                self.tracks = scene.filter { self.load($0) }
                self.selected = 0
                if !startup { self.dirty = true }
                self.busy = false
                self.loadingDemo = false
                if let url = self.pendingURL {
                    self.pendingURL = nil
                    self.open(url)
                }
            }
        }
    }
    func add(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        let slots = (0..<8).filter { i in !tracks.contains { $0.id == i } }
        guard urls.count <= slots.count else { error = "Only \(slots.count) of eight layers are free. Remove a layer first."; return }
        let loops = Set(extensions.filter { $0.plan.wrap }.map(\.filename))
        let names = Dictionary(uniqueKeysWithValues: library.map { ($0.url.path,$0.name) })
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let additions = try zip(slots, urls).map { slot, url in
                    var track = Track.initial(slot, try Clip.read(url, name: names[url.path]))
                    if loops.contains(url.lastPathComponent) {
                        track.p.region = DriftRegion(start: 0, end: UInt32(track.clip.count), fade_in: 0, fade_out: 0, reverse: 0, crossfade: 0)
                    }
                    return track
                }
                DispatchQueue.main.async {
                    for t in additions where self.load(t) { self.tracks.append(t); self.selected = t.id; self.dirty = true }
                    self.busy = false
                }
            } catch { DispatchQueue.main.async { self.error = error.localizedDescription; self.busy = false } }
        }
    }
    func stopListening() {
        listenRequest = nil
        takePreview = nil
        listening = nil
        if ready { check(drift_listen(host,nil,0)) }
    }

    func hear(_ sample: Sample) {
        hear(url: sample.url, id: sample.id)
    }
    @Published var takePreview: URL?
    func hear(url: URL, id: UUID = UUID(), seam: Bool = false) {
        if listening == id || (takePreview == url && !seam) { stopListening(); return }
        guard ready else { return }
        takePreview = url

        let request = UUID()
        listenRequest = request
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> Clip in
                let clip = try Clip.read(url)
                guard seam else { return clip }
                let edge = min(clip.count/2,48000)*2
                var cycle = Array(clip.samples.suffix(edge)) + Array(clip.samples.prefix(edge))
                // Fade the preview boundaries only, leaving the actual join untouched.
                for i in 0..<min(edge,960) {
                    let gain = Float(i/2) / 480
                    cycle[i] *= gain
                    cycle[cycle.count-1-i] *= gain
                }
                return Clip(name: "Loop join",samples: cycle + cycle + cycle)
            }
            DispatchQueue.main.async {
                guard self.listenRequest == request else { return }
                self.listenRequest = nil
                do {
                    let clip = try result.get()
                    if self.check(drift_listen(self.host,clip.samples,UInt32(clip.count))) { self.listening = id }
                    else { self.takePreview = nil }
                } catch { self.takePreview = nil; self.error = error.localizedDescription }
            }
        }
    }
    func favourite(_ item: Sample) {
        guard let i = library.firstIndex(where: { $0.id == item.id }) else { return }
        var updated = item
        updated.favourite.toggle()
        do { try updated.store(); library[i] = updated }
        catch { self.error = error.localizedDescription }
    }

    func export(_ options: ExportOptions, sample: Sample?) {
        guard !locked else { return }
        let url: URL
        if let sample { url = sample.url }
        else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.wav]
            panel.nameFieldStringValue = (options.scope == .scene ? title : current?.name ?? title) + ".wav"
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        }
        let destination = url.resolvingSymlinksInPath().path
        let protected = tracks.compactMap { $0.clip.url } + displayedTakes + library.map(\.url)
        guard !protected.contains(where: { $0.resolvingSymlinksInPath().path.caseInsensitiveCompare(destination) == .orderedSame }),
              !url.pathComponents.contains(where: { $0.lowercased().hasSuffix(".drift") }) else {
            error = "Choose a new filename outside the project to preserve the original audio."
            return
        }
        let job = Bounce(tracks: tracks, selected: selected, selection: waveRange, wind: wind, options: options)
        lastExport = nil
        exporting = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                if sample != nil {
                    try FileManager.default.createDirectory(at: Sample.folder, withIntermediateDirectories: true)
                }
                _ = try job.write(to: url)
                let stored: Sample?
                if var item = sample {
                    let clip = try Clip.read(url)
                    item.seconds = Double(clip.count)/48000
                    item.peaks = clip.peaks
                    try item.store()
                    stored = item
                } else { stored = nil }
                DispatchQueue.main.async {
                    self.exporting = false
                    self.lastExport = url
                    if let stored { self.library.insert(stored, at: 0) }
                }
            } catch {
                DispatchQueue.main.async {
                    self.exporting = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func capture(_ seconds: Int) {
        guard !saving, let host, let job = Capture(host,seconds: seconds) else { return }
        saving = true
        let destination = folder
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let url = try job.save(in: destination)
                DispatchQueue.main.async { self.takes.insert(url, at: 0); self.projectTakes.insert(url, at: 0); self.dirty = true; self.saving = false }
            } catch { DispatchQueue.main.async { self.error = error.localizedDescription; self.saving = false } }
        }
    }
    var displayedTakes: [URL] {
        let names = Set(projectTakes.map(\.lastPathComponent))
        return projectTakes + takes.filter { !names.contains($0.lastPathComponent) }
    }

    private func install(_ scene: Project, url: URL?) {
        waveViews.removeAll()
        cue = nil
        waveRange = nil
        lastExport = nil
        projectID = UUID()
        editingWave = false
        listen = .processed
        past.removeAll()
        future.removeAll()
        tracks = scene.tracks
        selected = scene.selected
        projectTakes = scene.takes
        extensions = scene.extensions
        projectURL = url
        volume = scene.monitor
        wind = scene.wind
        positions = Array(repeating: 0, count: 8)
        peak = 0
        connect()
        dirty = false
    }

    func newProject() {
        guard !locked else { return }
        confirmChanges { proceed in
            if proceed { self.install(Project(), url: nil) }
        }
    }

    func chooseProject() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.driftProject]
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        if loadingDemo { pendingURL = url; return }
        guard !locked else { error = "Please finish the current operation before opening a project."; return }
        confirmChanges { proceed in
            guard proceed else { return }
            self.projectTask = "Opening project…"
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try Project.read(url) }
                DispatchQueue.main.async {
                    self.projectTask = nil
                    switch result {
                    case .success(let scene):
                        self.install(scene, url: url)
                    case .failure(let failure):
                        self.error = "Couldn’t open " + url.lastPathComponent + ". " + failure.localizedDescription
                    }
                }
            }
        }
    }

    func confirmChanges(_ completion: @escaping (Bool) -> Void) {
        guard dirty else { completion(true); return }
        let alert = NSAlert()
        alert.messageText = "Save changes to “" + title + "”?"
        alert.informativeText = "Unsaved scene changes will be lost. Captured WAVs remain in Music."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Don’t Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: save(completion: completion)
        case .alertThirdButtonReturn: completion(true)
        default: completion(false)
        }
    }

    func save(asCopy: Bool = false, completion: @escaping (Bool) -> Void = { _ in }) {
        guard !locked else { completion(false); return }
        let url: URL
        if let current = projectURL, !asCopy {
            url = current
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.driftProject]
            panel.nameFieldStringValue = title + (asCopy && projectURL != nil ? " copy" : "") + ".drift"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let chosen = panel.url else { completion(false); return }
            url = chosen
        }
        projectTask = "Saving project…"
        let scene = Project(tracks: tracks, selected: selected, wind: wind, monitor: volume, takes: projectTakes, extensions: extensions)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try scene.write(to: url) }
            DispatchQueue.main.async {
                self.projectTask = nil
                switch result {
                case .success(let stored):
                    self.tracks = stored.tracks
                    self.projectTakes = stored.takes
                    self.projectURL = url
                    self.dirty = false
                    completion(true)
                case .failure(let failure):
                    self.error = "Couldn’t save " + url.lastPathComponent + ". " + failure.localizedDescription
                    completion(false)
                }
            }
        }
    }

    private func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        takes = urls.filter { $0.pathExtension == "wav" }.sorted { date($0) > date($1) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var session: Session?
    var restoreWindow: (() -> Void)?
    private var approved = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !approved, let s = session else { return .terminateNow }
        if s.locked {
            restoreWindow?()
            NSSound.beep()
            return .terminateCancel
        }
        guard s.dirty else { return .terminateNow }
        // Run the save panel and background write in the ordinary app run loop.
        // Cancelling a close must bring back the single window with its scene.
        DispatchQueue.main.async {
            s.confirmChanges { proceed in
                if proceed {
                    self.approved = true
                    sender.terminate(nil)
                } else {
                    self.restoreWindow?()
                }
            }
        }
        return .terminateCancel
    }
}
