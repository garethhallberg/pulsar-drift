import SwiftUI

@main
struct DriftApp: App {
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session = Session()
    var body: some Scene {
        Window("Pulsar Drift", id: "drift") {
            Studio(s: session)
                .frame(minWidth: 940, minHeight: 680)
                .preferredColorScheme(.dark)
                .onAppear {
                    delegate.session = session
                    delegate.restoreWindow = { openWindow(id: "drift") }
                }
                .onOpenURL { session.open($0) }
        }
        .defaultSize(width: 1120, height: 770)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project") { session.newProject() }.keyboardShortcut("n").disabled(session.locked || session.audition != nil)
                Button("Open Project…") { session.chooseProject() }.keyboardShortcut("o").disabled(session.locked || session.audition != nil)
                Divider()
                Button("Import Audio…") { session.choose() }.keyboardShortcut("i")
                    .disabled(session.locked || session.audition != nil)
                Button("Export Audio…") { session.showExport = true }.keyboardShortcut("e")
                    .disabled(session.locked || session.tracks.isEmpty)
                Button("Sample Library") { session.showLibrary = session.editingWave || !session.showLibrary; session.editingWave = false }
                    .keyboardShortcut("l").disabled(session.audition != nil || session.locked)
                Button("Reconnect Audio") { session.connect() }.disabled(session.locked || session.audition != nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Waveform Edit") { session.undoRegion() }
                    .keyboardShortcut("z").disabled(!session.canUndo)
                Button("Redo Waveform Edit") { session.redoRegion() }
                    .keyboardShortcut("z", modifiers: [.command,.shift]).disabled(!session.canRedo)
            }
            CommandGroup(replacing: .help) {
                Button("Pulsar Drift Tutorials") { openWindow(id: "tutorials") }
                    .keyboardShortcut("?", modifiers: .command)
            }
            CommandMenu("Selection") {
                Button("Move Start Earlier") { session.nudge(start: true, frames: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.control, .option]).disabled(!session.canNudge)
                Button("Move Start Later") { session.nudge(start: true, frames: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.control, .option]).disabled(!session.canNudge)
                Button("Move End Earlier") { session.nudge(start: false, frames: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.control, .option, .shift]).disabled(!session.canNudge)
                Button("Move End Later") { session.nudge(start: false, frames: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.control, .option, .shift]).disabled(!session.canNudge)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { session.save() }.keyboardShortcut("s").disabled(session.locked || session.audition != nil)
                Button("Save As…") { session.save(asCopy: true) }
                    .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(session.locked || session.audition != nil)
            }
        }
        Window("Pulsar Drift Tutorials", id: "tutorials") {
            Tutorials().preferredColorScheme(.dark)
        }
        .defaultSize(width: 600, height: 510)
    }
}

let sea = Color(red: 0.42, green: 0.86, blue: 0.79)
let ink = Color(red: 0.065, green: 0.102, blue: 0.135)
let slate = Color(red: 0.101, green: 0.155, blue: 0.195)
let colours: [Color] = [sea, .orange, .cyan, .purple, .pink, .yellow, .green, .indigo]

struct Studio: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "water.waves").font(.largeTitle).foregroundStyle(sea)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title + (s.dirty ? " •" : "")).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                    if let job = s.extensionJob {
                        HStack {
                            Text("Take \(s.extensionStep)/\(s.extensionTotal)")
                            ProgressView(value: s.extensionProgress).frame(width: 70)
                            Button("Cancel") { job.cancel() }.controlSize(.small)
                        }
                    } else if s.exporting {
                        Text("Rendering WAV…").foregroundStyle(sea)
                    } else if let url = s.lastExport, s.projectTask == nil && !s.busy {
                        Button("Show exported WAV") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            .buttonStyle(.plain).foregroundStyle(sea)
                    } else {
                        Text(s.projectTask ?? (s.busy ? "Preparing audio…" : "\(s.tracks.count) layers   ·   48 kHz stereo" + (s.title == "Humber at dusk" ? "   ·   Synthesised demo" : "")))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Button {
                    if s.editingWave { s.editingWave = false; s.showLibrary = true }
                    else { s.showLibrary.toggle() }
                } label: { Image(systemName: s.showLibrary ? "books.vertical.fill" : "books.vertical") }
                    .help("Sample library (⌘L)").disabled(s.audition != nil || s.busy)
                Button { s.showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(s.locked || s.tracks.isEmpty).help("Export WAV or save a sample (⌘E)")
                Menu {
                    Button("New Project") { s.newProject() }
                    Button("Open Project…") { s.chooseProject() }
                    Divider()
                    Button("Save") { s.save() }
                    Button("Save As…") { s.save(asCopy: true) }
                } label: { Label("Project", systemImage: "folder") }
                    .fixedSize().disabled(s.locked || s.audition != nil)
                if s.tracks.isEmpty { Button("Load demo") { s.demo() }.disabled(s.busy) }
                Button { s.choose() } label: { Label("Import audio", systemImage: "plus") }
                    .disabled(s.busy || s.tracks.count == 8 || s.audition != nil)
                Button {
                    s.toggle()
                } label: {
                    Label(s.playing ? "Stop" : (s.editingWave ? (s.cue == nil ? "Play selection" : "Play from cue") : "Play"),
                          systemImage: s.playing ? "stop.fill" : "play.fill")
                        .frame(width: s.editingWave ? 132 : 74)
                }
                .buttonStyle(.borderedProminent).tint(sea).foregroundStyle(ink)
                .keyboardShortcut(.space, modifiers: []).disabled(s.tracks.isEmpty || !s.ready || (s.editingWave && s.busy && !s.playing))
            }.controlSize(.large).padding(20)
            Divider()
            HStack(spacing: 0) {
                if s.editingWave, let current = s.current {
                    Waveform(s: s, track: current)
                        .id("\(s.projectID)-\(current.id)")
                } else {
                    if s.showLibrary { SampleLibrary(s: s); Divider() }
                    ScrollView {
                        VStack(spacing: 10) {
                            if s.tracks.isEmpty && !s.busy {
                                ContentUnavailableView("Import a field recording", systemImage: "waveform",
                                    description: Text("Choose mono or stereo WAV, AIFF or M4A files."))
                            }
                            ForEach(s.tracks) { track in
                                LaneView(s: s, track: track)
                            }
                            takes
                        }.padding(18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard !s.busy, !urls.isEmpty, urls.allSatisfy({ $0.isFileURL }) else { return false }
                        s.add(urls)
                        return true
                    }
                    if !s.showLibrary {
                        Divider()
                        ScrollView {
                            if let track = s.current {
                                Inspector(s: s, track: track).padding(18)
                            }
                        }.frame(width: 262).background(slate.opacity(0.6))
                    }
                }
            }
            Divider()
            transport
        }.background(ink).tint(sea)
        .disabled(s.projectTask != nil)
        .sheet(isPresented: $s.showExport) { ExportPanel(s: s).preferredColorScheme(.dark) }
        .alert("Pulsar Drift", isPresented: Binding(get: { s.error != nil }, set: { if !$0 { s.error = nil } })) {
            Button("OK") { s.error = nil }
        } message: { Text(s.error ?? "") }
    }
    var takes: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Saved takes").font(.headline)
                Text("\(s.projectTakes.count) in project").foregroundStyle(.secondary)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.open(s.folder) }.disabled(s.takes.isEmpty)
            }
            if s.displayedTakes.isEmpty {
                Text("Capture a moment during playback or after stopping.").foregroundStyle(.secondary)
            }
            ForEach(s.displayedTakes, id: \.self) { url in
                HStack {
                    Image(systemName: "waveform").foregroundStyle(sea)
                    Text(url.lastPathComponent).lineLimit(1)
                    if s.projectTakes.contains(url) {
                        Image(systemName: "folder.fill").foregroundStyle(sea).help("Included in this project")
                    }
                    Spacer()
                    TakePreview(s: s, url: url)
                    Button("Add layer") { s.add([url]) }.disabled(s.busy || s.tracks.count == 8 || s.audition != nil)
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
        }.padding(.top, 10)
    }
    var transport: some View {
        let time = Double(s.elapsed)/48000
        let available = min(60, Double(s.history)/48000)
        return HStack(spacing: 18) {
            VStack(alignment: .leading) {
                Text(String(format: "%02d:%04.1f", Int(time)/60, time.truncatingRemainder(dividingBy: 60)))
                    .font(.system(size: 24, design: .monospaced))
                ProgressView(value: Double(min(1, s.peak))).tint(s.peak > 1 ? .red : sea)
            }.frame(width: 126)
            VStack(alignment: .leading) {
                Text("Monitor").foregroundStyle(.secondary)
                Slider(value: $s.volume).accessibilityLabel("Monitor volume")
            }.frame(width: 130)
            Spacer()
            VStack(alignment: .trailing) {
                Text(s.saving ? "Saving…" : "Capture last").font(.headline)
                Text(String(format: "%.1f s available", available)).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack {
                ForEach([5,10,30,60], id: \.self) { seconds in
                    Button("\(seconds)s") { s.capture(seconds) }.frame(minWidth: 47)
                        .help("Save up to \(seconds) seconds as a stereo WAV")
                }
            }.controlSize(.large).disabled(s.saving || available == 0)
        }.padding(20).background(slate)
    }
}

struct LaneView: View {
    @ObservedObject var s: Session
    let track: Track
    var body: some View {
        let tint = colours[track.id]
        let pos = s.positions[track.id]
        let active = s.selected == track.id
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(track.name).font(.headline).lineLimit(1).truncationMode(.middle)
                let mode = ["Loop","Event","Once"][Int(track.p.mode)]
                Text(String(format: "%@  ·  %.1f s", mode, Double(track.region.length)/48000))
                    .font(.callout).foregroundStyle(.secondary)
                let level = s.meters[track.id]
                ProgressView(value: min(1, max(0, (20*log10(max(level,0.001))+60)/60)))
                    .tint(level>1 ? Color.red : tint).controlSize(.small)
                    .accessibilityLabel("Layer peak").help(String(format:"%.1f dBFS",20*log10(max(level,0.000001))))
            }.frame(width: 158, alignment: .leading)
            Canvas { context, size in
                let mid = size.height/2
                let peaks = track.output.peaks
                var path = Path()
                let columns = max(1, Int(size.width / 2))
                for i in 0..<columns {
                    let source = track.region.reverse ? columns-1-i : i
                    let frame = track.region.start + source*track.region.length/columns
                    let height = max(0.6, CGFloat(peaks[frame*peaks.count/track.clip.count])*mid)
                    let x = CGFloat(i)*2
                    path.move(to: CGPoint(x:x, y:mid-height))
                    path.addLine(to: CGPoint(x:x, y:mid+height))
                }
                context.stroke(path, with: .color(tint.opacity(track.p.mute == 1 ? 0.18 : 0.85)), lineWidth: 1.35)
                if s.playing && pos != UInt64.max {
                    let x = CGFloat(pos)/CGFloat(track.region.length)*size.width
                    context.fill(Path(CGRect(x:x, y:0, width:1.5, height:size.height)), with: .color(.white))
                }
            }.frame(height: 61)
            HStack(spacing: 6) {
                Button { s.selected = track.id; s.editingWave = true } label: {
                    Image(systemName: "waveform")
                }.help("Edit waveform")
                Button("M") { s.edit(track.id) { $0.mute ^= 1 } }
                    .foregroundStyle(track.p.mute != 0 ? Color.orange : .primary).help("Mute")
                Button("S") { s.edit(track.id) { $0.solo ^= 1 } }
                    .foregroundStyle(track.p.solo != 0 ? Color.yellow : .primary).help("Solo")
            }.fontWeight(.bold)
        }.padding(14).background(slate, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? tint : .clear))
            .contentShape(Rectangle()).onTapGesture { s.selected = track.id }
    }
}

struct Inspector: View {
    @State private var renaming = false
    @State private var proposedName = ""
    @ObservedObject var s: Session
    let track: Track
    func binding<T>(_ key: WritableKeyPath<DriftParams,T>) -> Binding<T> {
        Binding(get: { track.p[keyPath:key] }, set: { value in s.edit(track.id) { $0[keyPath:key] = value } })
    }
    func slider(_ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>, _ format: String = "%.2f") -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(track.name).font(.title3.bold()).lineLimit(1).foregroundStyle(colours[track.id])
            HStack {
                Button("Rename…") { proposedName = track.name; renaming = true }
                    .disabled(s.locked)
                Button("Duplicate") { s.duplicate(track.id) }
                    .disabled(s.locked || s.playing || s.tracks.count >= 8)
            }
            .alert("Rename layer", isPresented: $renaming) {
                TextField("Layer name", text: $proposedName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { s.rename(track.id, to: proposedName) }
                    .disabled(proposedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !s.editingWave {
                HStack {
                    Button { s.editingWave = true } label: { Label("Edit waveform", systemImage: "waveform") }
                    Button("Extend…") { s.openExtend = true; s.editingWave = true }
                }
            }
            Picker("Playback", selection: binding(\.mode)) {
                Text("Loop").tag(UInt32(0))
                Text("Event").tag(UInt32(1))
                Text("Once").tag(UInt32(2))
            }.labelsHidden().pickerStyle(.segmented)
            if track.p.mode == 1 {
                slider("Min wait", binding(\.min_wait), 0...min(119,track.p.max_wait - 0.1), "%.1f s")
                slider("Max wait", binding(\.max_wait), (track.p.min_wait + 0.1)...120, "%.1f s")
            }
            slider("Level", binding(\.gain), 0...1.5)
            slider("Pan", binding(\.pan), -1...1, "%+.2f")
            slider("Speed", binding(\.speed), 0.25...2, "%.2f ×")
            slider("Distance", binding(\.distance), 0...1)
            slider("Wind response", binding(\.wind), -1...1, "%+.2f")
            Divider()
            slider("Scene wind", $s.wind, 0...1)
            Button("Remove layer", role: .destructive) { s.remove(track.id) }.disabled(s.busy)
        }
    }
}
