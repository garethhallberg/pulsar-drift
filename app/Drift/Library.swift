import SwiftUI

struct ExportPanel: View {
    @ObservedObject var s: Session
    @State private var options: ExportOptions
    @State private var store = false
    @State private var item: Sample

    init(s: Session) {
        self.s = s
        let selection = s.editingWave && s.waveRange != nil
        _options = State(initialValue: ExportOptions(scope: selection ? .selection : .layer))
        _item = State(initialValue: Sample(name: s.current?.clip.name ?? s.title))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export audio").font(.title2.bold())
            Picker("Source", selection: $options.scope) {
                if s.editingWave && s.waveRange != nil { Text("Selection").tag(ExportScope.selection) }
                Text("Layer").tag(ExportScope.layer)
                Text("Scene").tag(ExportScope.scene)
            }.pickerStyle(.segmented).labelsHidden()
            if options.scope == .scene {
                HStack {
                    Text("Duration")
                    TextField("Seconds", value: $options.duration, format: .number)
                        .frame(width: 90)
                    Text("seconds")
                    Spacer()
                    Button("3 min") { options.duration = 180 }
                }
                Text("From the start, including mix settings and seeded events. Up to 600 seconds.")
                    .foregroundStyle(.secondary)
            } else if let track = s.current {
                Text(track.clip.name).lineLimit(1)
                Toggle("Bake loop crossfade into WAV", isOn: $options.bakeLoop)
                Text(options.bakeLoop ? "Exports one cycle, shortened by the overlap." : "One pass with speed, direction and fades, before mixer controls.")
                    .foregroundStyle(.secondary)
            }
            Toggle("Include repairs and filters", isOn: $options.processed)
            Divider()
            HStack {
                Picker("WAV", selection: $options.bits) {
                    Text("16-bit PCM").tag(16)
                    Text("24-bit PCM").tag(24)
                    Text("32-bit float").tag(32)
                }
                Picker("Rate", selection: $options.rate) {
                    ForEach([24000,44100,48000,96000],id: \.self) { hz in
                        Text("\(Double(hz)/1000, specifier: "%g") kHz").tag(hz)
                    }
                }
            }
            HStack {
                Toggle("Normalise peak", isOn: $options.normalise)
                Spacer()
                Stepper("\(options.target, specifier: "%.1f") dBFS", value: $options.target, in: -24...0, step: 0.5)
                    .fixedSize().disabled(!options.normalise)
            }
            Divider()
            Toggle("Save in sample library", isOn: $store)
            if store {
                TextField("Sample name", text: $item.name)
                TextField("Location", text: $item.location)
                TextField("Tags, separated by commas", text: $item.tags)
                HStack {
                    DatePicker("Recorded", selection: $item.date, displayedComponents: .date)
                    Spacer()
                    Toggle("Favourite", isOn: $item.favourite)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { s.showExport = false }.keyboardShortcut(.cancelAction)
                Button(store ? "Save sample" : "Export WAV…") {
                    let sample = store ? item : nil
                    s.showExport = false
                    DispatchQueue.main.async { s.export(options, sample: sample) }
                }.keyboardShortcut(.defaultAction)
                    .disabled((store && item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ||
                              (options.scope == .scene && !(0.001...600).contains(options.duration)))
            }
        }.frame(width: 425).padding(24)
    }
}

struct SampleLibrary: View {
    @ObservedObject var s: Session
    @State private var search = ""
    @State private var favourites = false
    var results: [Sample] {
        s.library.filter {
            (!favourites || $0.favourite) &&
            (search.isEmpty || [$0.name,$0.tags,$0.location].joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text("Samples").font(.headline)
                Spacer()
                Button { favourites.toggle() } label: { Image(systemName: favourites ? "star.fill" : "star") }
                    .help("Show favourites")
            }
            TextField("Name, location or tag", text: $search)
            if results.isEmpty {
                Text(s.library.isEmpty ? "Choose Export and tick Save in sample library to keep a sound here." : "No matching samples.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(results) { sample in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button { s.favourite(sample) } label: {
                                    Image(systemName: sample.favourite ? "star.fill" : "star").foregroundStyle(.yellow)
                                }.buttonStyle(.plain)
                                Text(sample.name).lineLimit(1).fontWeight(.medium)
                            }
                            Canvas { context, size in
                                var wave = Path()
                                for (i,v) in sample.peaks.enumerated() {
                                    let x = CGFloat(i)*size.width/CGFloat(sample.peaks.count)
                                    let mid = size.height/2
                                    wave.move(to: CGPoint(x:x,y:mid*(1-CGFloat(v))))
                                    wave.addLine(to: CGPoint(x:x,y:mid*(1+CGFloat(v))))
                                }
                                context.stroke(wave, with: .color(sea), lineWidth: 1)
                            }.frame(height: 36)
                            Text([sample.location, sample.tags, sample.date.formatted(date: .abbreviated, time: .omitted)]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .lineLimit(2).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button { s.hear(sample) } label: { Image(systemName: s.listening == sample.id ? "stop.fill" : "play.fill") }
                                    .disabled(!s.ready).help("Audition through monitor only")
                                Text("\(sample.seconds, specifier: "%.2f") s").monospacedDigit()
                                Spacer()
                                Button { s.add([sample.url]) } label: { Image(systemName: "plus") }
                                    .disabled(s.busy || s.tracks.count == 8).help("Add layer")
                                Button { NSWorkspace.shared.activateFileViewerSelecting([sample.url]) } label: { Image(systemName: "folder") }
                                    .help("Reveal WAV")
                            }.controlSize(.small)
                        }.contentShape(Rectangle()).draggable(sample.url)
                        Divider()
                    }
                }
            }
        }.padding(12).frame(width: 225).background(slate.opacity(0.55))
            .onDisappear { s.stopListening() }
    }
}
