import SwiftUI

private func seconds(_ frames: Int) -> String {
    String(format: "%.3f s", Double(frames) / 48000)
}

// All selection and viewport bounds are in original source frames.
struct Waveform: View {
    @ObservedObject var s: Session
    let track: Track
    @State private var selection: Range<Int>
    @State private var offset = 0
    @State private var span: Int
    @State private var anchor: Int?
    @State private var tab = 0
    @State private var donor: Range<Int>?
    @State private var fadeDraft: Region?

    init(s: Session, track: Track) {
        self.s = s
        self.track = track
        _selection = State(initialValue: track.region.start..<track.region.end)
        _span = State(initialValue: track.clip.count)
    }

    var n: Int { track.clip.count }
    var tint: Color { colours[track.id] }
    var region: Region { fadeDraft ?? track.region }
    var blocked: Bool { s.playing || s.locked }
    func zoom(_ length: Int, center: Int) {
        span = min(n, max(32, length))
        offset = max(0, min(n-span, center-span/2))
    }
    var body: some View {
        HStack(spacing: 0) {
            editor
            Divider()
            VStack(spacing: 0) {
                Picker("Inspector", selection: $tab) {
                    Text("Sample").tag(0)
                    Text("Repair").tag(1)
                    Text("Mix").tag(2)
                }.labelsHidden().pickerStyle(.segmented).padding([.horizontal,.top], 14)
                ScrollView {
                    if tab == 0 {
                        SampleTools(s: s, track: track, selection: $selection).padding(14)
                    } else if tab == 1 {
                        RepairPanel(s: s, track: track, selection: $selection, donor: $donor)
                            .padding(14)
                    } else {
                        Inspector(s: s, track: track).padding(14).disabled(s.audition != nil)
                    }
                }
            }.frame(width: 272).background(slate.opacity(0.6))
        }
        .onAppear { s.listen = .processed; s.waveRange = selection }
        .onChange(of: selection) { _, newValue in s.waveRange = newValue }
    }

    var editor: some View {
        VStack(spacing: 12) {
            HStack {
                Button { s.editingWave = false } label: { Label("Layers", systemImage: "chevron.left") }
                    .disabled(s.audition != nil)
                Text(track.clip.name).font(.headline).lineLimit(1)
                Spacer()
                Button { s.undoRegion() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Undo waveform edit").disabled(!s.canUndo)
                Button { s.redoRegion() } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("Redo waveform edit").disabled(!s.canRedo)
                Button("Reset trim") { s.apply(Region(0,n)) }.help("Reset trim, fades and reverse. Keep repairs.").disabled(blocked || track.region == Region(0,n))
            }
            HStack {
                Text("Source").foregroundStyle(.secondary)
                Text(seconds(n)).monospacedDigit()
                Spacer()
                Button { zoom(span*2, center: offset+span/2) } label: { Image(systemName:"minus.magnifyingglass") }
                    .disabled(span == n)
                Button { zoom(span/2, center: offset+span/2) } label: { Image(systemName:"plus.magnifyingglass") }
                    .disabled(span <= 32)
                Button("Fit selection") { zoom(selection.count, center: selection.lowerBound+selection.count/2) }
                Button("Fit all") { zoom(n, center: n/2) }
            }
            HStack(spacing: 0) {
                ForEach(0...4, id: \.self) { tick in
                    if tick > 0 { Spacer() }
                    Text(String(format:"%.3f",Double(offset+span*tick/4)/48000))
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            plot
            HStack {
                Text(seconds(offset))
                Slider(value: Binding(get: { Double(offset) }, set: { offset = Int($0) }),
                       in: 0...Double(max(1,n-span))).disabled(span == n).accessibilityLabel("Scroll source")
                Text(seconds(offset+span))
            }.monospacedDigit().foregroundStyle(.secondary)
            HStack {
                Text("Selection").foregroundStyle(.secondary)
                Text(seconds(selection.lowerBound) + " – " + seconds(selection.upperBound)).monospacedDigit()
                Spacer()
                Text(seconds(selection.count)).monospacedDigit().foregroundStyle(tint)
                Button("Select all") { selection = 0..<n }.keyboardShortcut("a").disabled(s.audition != nil)
            }
            HStack {
                Button {
                    if s.audition == nil { s.preview(selection) } else { s.toggle() }
                } label: {
                    Label(s.audition == nil ? "Loop selection" : "Stop loop", systemImage: s.audition == nil ? "repeat" : "stop.fill")
                }.disabled(!s.ready || (blocked && s.audition == nil))
                Spacer()
                Group {
                    Button("Trim") { s.apply(region.selecting(selection)) }.keyboardShortcut("t")
                        .disabled(selection == region.start..<region.end)
                    Button("New layer") { s.extract(selection) }.disabled(s.tracks.count >= 8)
                    Button {
                        var edit = region
                        edit.reverse.toggle()
                        s.apply(edit)
                    } label: { Label("Reverse", systemImage: region.reverse ? "checkmark.circle.fill" : "arrow.left") }
                        .help("Reverse the current playback region")
                }.disabled(blocked)
            }
            Divider()
            HStack(spacing: 20) {
                fade("Fade in", key: \.fadeIn)
                fade("Fade out", key: \.fadeOut)
            }.disabled(blocked)
            Text(s.playing ? "Stop playback to edit the layer." : "Drag to select or adjust either edge. Trim sets the playback region. Fades and reverse apply to that region.")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .onChange(of: selection) { _, range in
            if range.upperBound <= offset || range.lowerBound >= offset+span {
                zoom(max(span,range.count), center: range.lowerBound+range.count/2)
            }
        }
        .onChange(of: track.region) { old, new in
            if old.start != new.start || old.end != new.end {
                selection = new.start..<new.end
                if new.start < offset || new.end > offset+span { zoom(n, center: n/2) }
            }
        }
    }

    func fade(_ title: String, key: WritableKeyPath<Region,Int>) -> some View {
        // Square the slider travel for fine adjustment near zero.
        let value = Binding<Double>(
            get: { sqrt(Double(region[keyPath:key])/Double(region.length)) },
            set: { x in
                var draft = region
                draft[keyPath:key] = Int((x*x*Double(draft.length)).rounded())
                fadeDraft = draft
            })
        return VStack {
            HStack { Text(title); Spacer(); Text(seconds(region[keyPath:key])).monospacedDigit() }
            Slider(value: value, in: 0...1, onEditingChanged: { active in
                if !active, let edit = fadeDraft { s.apply(edit); fadeDraft = nil }
            }).accessibilityLabel(title)
        }
    }

    var plot: some View {
        GeometryReader { geo in
            let width = max(1,geo.size.width)
            let k = width / CGFloat(span)
            let left = CGFloat(selection.lowerBound-offset)*k
            let right = CGFloat(selection.upperBound-offset)*k
            let playing = s.audition ?? region
            ZStack(alignment: .topLeading) {
                StereoTrace(clip: track.output, offset: offset, span: span, region: region, tint: tint)
                    .equatable()
                    .id(track.repairs)
                ForEach(track.repairs.edits.indices, id: \.self) { i in
                    let op = track.repairs.edits[i]
                    Rectangle().fill(op.donor == nil ? Color.orange : Color.cyan)
                        .frame(width: max(2, CGFloat(op.end-op.start)*k), height: 4)
                        .offset(x: CGFloat(op.start-offset)*k, y: geo.size.height-4)
                }
                if let donor {
                    Rectangle().stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [5,3]))
                        .frame(width: CGFloat(donor.count)*k).offset(x: CGFloat(donor.lowerBound-offset)*k)
                }
                Rectangle().fill(tint.opacity(0.13)).frame(width: right-left).offset(x: left)
                ForEach([left,right], id: \.self) { edge in
                    Rectangle().fill(tint).frame(width: 2).offset(x: edge-1)
                    RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 9,height: 16).offset(x: edge-4.5)
                }
                if s.playing && s.positions[track.id] != UInt64.max {
                    let position = Int(s.positions[track.id])
                    let frame = playing.reverse ? playing.end-1-position : playing.start+position
                    Rectangle().fill(.white).frame(width: 1.5).offset(x: CGFloat(frame-offset)*k)
                }
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard s.audition == nil else { return }
                let x = drag.startLocation.x
                if anchor == nil {
                    if abs(x-left) <= 7 { anchor = selection.upperBound }
                    else if abs(x-right) <= 7 { anchor = selection.lowerBound }
                    else { anchor = min(n,max(0,offset+Int(x/k))) }
                }
                let a = anchor ?? 0
                let b = min(n,max(0,offset+Int((drag.location.x/k).rounded())))
                let start = min(n-8,min(a,b))
                selection = start..<max(start+8,max(a,b))
            }.onEnded { _ in anchor = nil })
        }.frame(minHeight: 124, maxHeight: .infinity)
    }
}

private struct StereoTrace: View, Equatable {
    let clip: Clip
    let offset, span: Int
    let region: Region
    let tint: Color
    static func == (a: Self, b: Self) -> Bool {
        // Parent identity changes with the project and layer.
        a.offset == b.offset && a.span == b.span && a.region == b.region && a.tint == b.tint
    }
    var body: some View {
        Canvas { context, size in
            let w = max(1,Int(size.width))
            let h = size.height
            let scale = size.width/CGFloat(span)
            func x(_ frame: Int) -> CGFloat { CGFloat(frame-offset)*scale }
            let active = CGRect(x: x(region.start), y: 0, width: CGFloat(region.length)*scale, height: h)
            context.fill(Path(active), with: .color(slate))
            var lines = Path()
            for i in 0..<w {
                let a = offset+i*span/w
                let b = max(a+1,offset+(i+1)*span/w)
                let v = clip.envelope(a..<b)
                for c in 0..<2 {
                    let mid = h * (c == 0 ? 0.25 : 0.75)
                    lines.move(to: CGPoint(x: CGFloat(i), y: mid-h*0.23*CGFloat(v[2*c+1])-0.4))
                    lines.addLine(to: CGPoint(x: CGFloat(i), y: mid-h*0.23*CGFloat(v[2*c])+0.4))
                }
            }
            context.stroke(lines, with: .color(tint.opacity(0.35)), lineWidth: 1)
            context.drawLayer { layer in
                layer.clip(to: Path(active))
                layer.stroke(lines, with: .color(tint), lineWidth: 1)
            }
            var fades = Path()
            let l = region.reverse ? region.fadeOut : region.fadeIn
            let r = region.reverse ? region.fadeIn : region.fadeOut
            for (start, end) in [(region.start,region.start+l),(region.end,region.end-r)] where start != end {
                fades.move(to: CGPoint(x:x(start),y:h))
                fades.addLine(to: CGPoint(x:x(end),y:0))
                fades.addLine(to: CGPoint(x:x(start),y:0))
                fades.closeSubpath()
            }
            context.fill(fades, with: .color(.black.opacity(0.45)))
            context.stroke(fades, with: .color(.orange), lineWidth: 1.5)
        }.background(.black.opacity(0.4))
    }
}

private struct RepairPanel: View {
    @ObservedObject var s: Session
    let track: Track
    @Binding var selection: Range<Int>
    @Binding var donor: Range<Int>?
    @State private var gain = -12.0
    @State private var edge = 20.0
    @State private var highPass = 80.0
    @State private var notch = 50
    @State private var removeRumble = false
    @State private var removeHum = false

    var settings: Repairs { track.repairs }
    var filters: Repairs {
        var next = settings
        next.highPass = removeRumble ? Float(highPass) : 0
        next.notch = removeHum ? Float(notch) : 0
        return next
    }
    func syncFilters() {
        removeRumble = settings.highPass > 0
        removeHum = settings.notch > 0
        highPass = removeRumble ? Double(settings.highPass) : 80
        notch = removeHum ? Int(settings.notch) : 50
    }
    func append(_ edit: Repair) {
        var next = settings
        next.edits.append(edit)
        s.repair(next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !settings.isEmpty {
                compare
                Divider()
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Whole layer").font(.headline)
                Toggle("High-pass", isOn: $removeRumble)
                HStack {
                    Slider(value: $highPass, in: 20...300, step: 1).accessibilityLabel("High-pass cutoff")
                    Text("\(Int(highPass)) Hz").monospacedDigit()
                }.disabled(!removeRumble)
                Toggle("Hum notch", isOn: $removeHum)
                HStack {
                    Stepper("\(notch) Hz", value: $notch, in: 40...400)
                    Button("50") { notch = 50 }
                    Button("60") { notch = 60 }
                }.disabled(!removeHum)
                Button("Apply filters") { s.repair(filters) }.disabled(filters == settings)
                Divider()
                selectionTools
                if !settings.isEmpty {
                    Divider()
                    editList
                }
            }.disabled(s.playing || s.locked)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { syncFilters() }
        .onChange(of: settings) { _,_ in syncFilters() }
    }

    var compare: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Loop audition").font(.headline)
            Picker("Listen to", selection: Binding(get: { s.listen }, set: { s.compare($0, matched: s.levelMatch) })) {
                ForEach(Listen.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
            Toggle("Match levels", isOn: Binding(get: { s.levelMatch }, set: { s.compare(s.listen, matched: $0) }))
                .disabled(s.listen == .difference)
            Text(s.listen == .difference ? "Original minus processed, including patches." : "Loop a selection to compare. Scene playback always uses the repairs.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(s.playing && s.audition == nil)
    }

    var selectionTools: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Selection").font(.headline)
                Spacer()
                Text(seconds(selection.count)).monospacedDigit()
            }
            HStack {
                Text("Edges")
                Slider(value: $edge, in: 1...250, step: 1).accessibilityLabel("Edge fade duration")
                Text("\(Int(edge)) ms").monospacedDigit()
            }
            HStack {
                Slider(value: $gain, in: -60 ... -1, step: 1).accessibilityLabel("Selection attenuation")
                Text("\(Int(gain)) dB").monospacedDigit()
            }
            Button("Reduce gain") { append(Repair(selection, edgeMS: Int(edge), db: Float(gain))) }
            Divider()
            Text("Replacement patch").font(.headline)
            Text("Mark a clean stretch first. Then select the interruption to replace.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Mark clean audio") { donor = selection }
                if donor != nil { Button("Clear") { donor = nil } }
            }
            if let donor {
                let enough = donor.count >= selection.count
                let separate = !donor.overlaps(selection)
                Text("Source at \(seconds(donor.lowerBound)) · \(seconds(donor.count))").foregroundStyle(.yellow)
                if !separate || !enough {
                    Text(!separate ? "Select a separate target." : "Choose a longer clean stretch.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button("Patch selection") {
                    append(Repair(selection, edgeMS: Int(edge), donor: donor.lowerBound))
                }.disabled(!enough || !separate)
            }
        }
    }

    var editList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(settings.edits.indices, id: \.self) { i in
                let op = settings.edits[i]
                HStack {
                    Button {
                        selection = op.start..<op.end
                    } label: {
                        Text((op.donor == nil ? "\(Int(op.db)) dB" : "Patch") + " at " + seconds(op.start))
                    }.buttonStyle(.plain).foregroundStyle(op.donor == nil ? Color.orange : Color.cyan)
                    Spacer()
                    Button {
                        var next = settings
                        next.edits.remove(at: i)
                        s.repair(next)
                    } label: { Image(systemName: "xmark") }.help("Remove this repair")
                }
            }
            Button("Clear all repairs") { s.repair(Repairs()) }
        }
    }
}

private struct SampleTools: View {
    @ObservedObject var s: Session
    let track: Track
    @Binding var selection: Range<Int>
    @State private var threshold = -48.0
    @State private var crossfade: Double?
    private var n: Int { track.clip.count }
    private var region: Region { track.region }

    private func endpoint(_ title: String, start: Bool) -> some View {
        let value = Binding<Int>(get: { start ? selection.lowerBound : selection.upperBound }, set: { frame in
            if start {
                selection = max(0,min(frame,selection.upperBound-8))..<selection.upperBound
            } else {
                selection = selection.lowerBound..<min(n,max(frame,selection.lowerBound+8))
            }
        })
        return HStack {
            Text(title).frame(width: 34, alignment: .leading)
            TextField(title, value: value, format: .number.grouping(.never)).monospacedDigit()
            Stepper(title, value: value, in: 0...n).labelsHidden()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Selection in frames").font(.headline)
            endpoint("Start", start: true)
            endpoint("End", start: false)
            Button("Snap to zero crossings") { selection = track.output.zeroCrossings(selection) }
                .help("Search within 10 ms of each boundary")
            Divider()
            HStack {
                Text("Silence")
                Slider(value: $threshold, in: -90 ... -12, step: 1).accessibilityLabel("Silence threshold")
                Text("\(Int(threshold)) dB").monospacedDigit()
            }
            Button("Trim silence") {
                if let r = track.output.trimSilence(in: selection, threshold: Float(pow(10,threshold/20))) {
                    selection = r
                    s.apply(region.selecting(r))
                } else { s.error = "Nothing exceeds this threshold. Try a lower value." }
            }
            Button("Split at selection start") { s.split(at: selection.lowerBound) }
                .disabled(selection.lowerBound < region.start+8 || selection.lowerBound > region.end-8 || s.tracks.count == 8)
                .help("Divide the playback region into two independent layers")
            Divider()
            Text("Loop points").font(.headline)
            Text(seconds(region.start) + " – " + seconds(region.end)).monospacedDigit()
            Button("Set loop to selection") {
                s.apply(region.selecting(selection))
                s.edit(track.id) { $0.mode = 0 }
            }
            let value = Binding<Double>(get: { crossfade ?? Double(region.overlap) },set: { crossfade = $0 })
            HStack {
                Text("Crossfade")
                Spacer()
                Text("\(value.wrappedValue/48, specifier: "%.2f") ms").monospacedDigit()
            }
            Slider(value: value, in: 0...Double(min(48000,region.length/4)), step: 1, onEditingChanged: { active in
                if !active, let frames = crossfade {
                    var edited = region
                    edited.crossfade = Int(frames)
                    s.apply(edited)
                    crossfade = nil
                }
            }).accessibilityLabel("Loop overlap")
            Text("Use Loop selection to check the join. Choose Export to normalise, save a WAV or add a sample to the library.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(s.playing || s.locked)
    }
}
