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
    @State private var fadeSide: Bool?
    @State private var grabbedEdge = false
    @State private var tab = 0
    @State private var donor: Range<Int>?
    @State private var fadeDraft: Region?

    init(s: Session, track: Track) {
        self.s = s
        self.track = track
        let saved = s.waveViews[track.id]
        _selection = State(initialValue: saved?.selection ?? (track.region.start..<track.region.end))
        _offset = State(initialValue: saved?.offset ?? 0)
        _span = State(initialValue: saved?.span ?? track.clip.count)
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
                    Text("Extend").tag(3)
                    Text("Mix").tag(2)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).padding([.horizontal,.top], 10)
                ScrollView {
                    if tab == 0 {
                        SampleTools(s: s, track: track, selection: $selection).padding(14)
                    } else if tab == 1 {
                        RepairPanel(s: s, track: track, selection: $selection, donor: $donor)
                            .padding(14)
                    } else if tab == 3 {
                        ExtendPanel(s: s, track: track, selection: $selection).padding(12)
                    } else {
                        Inspector(s: s, track: track).padding(14).disabled(s.audition != nil)
                    }
                }
            }.frame(width: 272).background(slate.opacity(0.6))
        }
        .onAppear {
            if s.playing && s.audition == nil { s.toggle() }
            if s.takePreview != nil { s.stopListening() }
            s.listen = .processed
            s.cue = s.waveViews[track.id]?.cue
            s.waveRange = selection
            if s.openExtend { tab = 3; s.openExtend = false }
        }
        .onChange(of: selection) { _, value in
            s.cue = nil
            s.waveRange = value
            remember()
        }
        .onChange(of: s.waveRange) { _, value in
            if let value, s.selected == track.id, value != selection { selection = value }
        }
        .onChange(of: offset) { remember() }
        .onChange(of: span) { remember() }
        .onChange(of: s.cue) { remember() }
    }

    func remember() {
        guard track.id == s.selected else { return }
        s.waveViews[track.id] = WaveViewState(selection: selection, offset: offset, span: span, cue: s.cue)
    }

    var editor: some View {
        VStack(spacing: 12) {
            HStack {
                Button { s.editingWave = false } label: { Label("Layers", systemImage: "chevron.left") }
                    .disabled(s.audition != nil)
                Text(track.name).font(.headline).lineLimit(1)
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
                if let cue = s.cue {
                    Button { s.cue = nil } label: {
                        Label(seconds(cue), systemImage: "xmark.circle")
                    }.help("Clear playhead and play the selection again").disabled(s.playing)
                }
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
                Button("Select all") { s.cue = nil; selection = 0..<n }.keyboardShortcut("a").disabled(s.audition != nil)
            }
            HStack {
                Button {
                    if s.audition == nil { s.preview(selection) } else { s.toggle() }
                } label: {
                    Label(s.audition == nil ? "Loop selection" : (s.singlePass == nil ? "Stop loop" : "Stop selection"), systemImage: s.audition == nil ? "repeat" : "stop.fill")
                }.disabled(!s.ready || (blocked && s.audition == nil))
                Spacer()
                Group {
                    Button("Crop to selection") { s.cue = nil; s.apply(region.selecting(selection)) }
                        .buttonStyle(.borderedProminent).tint(sea).foregroundStyle(ink).keyboardShortcut("t")
                        .help("Keep the highlighted audio on this layer (⌘T). The source remains intact.")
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
            Text(s.playing ? "Stop playback to edit the layer." : "Click to cue · Drag to select · Drag orange handles to fade · Space to listen")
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
        let preview = region.selecting(selection)
        let limit = Double(min(region.length, preview.length))
        let value = Binding<Double>(
            get: { sqrt(Double(preview[keyPath:key])/limit) },
            set: { x in
                var draft = region
                draft[keyPath:key] = Int((x*x*limit).rounded())
                fadeDraft = draft
            })
        return VStack {
            HStack { Text(title); Spacer(); Text(seconds(preview[keyPath:key])).monospacedDigit() }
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
                if tab == 3 {
                    ForEach(track.plan.marks.indices, id: \.self) { index in
                        let mark = track.plan.marks[index]
                        Rectangle().fill(mark.event ? Color.orange : sea)
                            .frame(width: max(2, CGFloat(mark.end-mark.start)*k), height: 7)
                            .offset(x: CGFloat(mark.start-offset)*k, y: mark.event ? 27 : 18)
                    }
                    if track.plan.preserve {
                        let length = min(4800, region.end-region.start)
                        Rectangle().fill(.yellow.opacity(0.32))
                            .frame(width: max(2, CGFloat(length)*k))
                            .offset(x: CGFloat(region.end-length-offset)*k)
                    }
                }
                if let donor {
                    Rectangle().stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [5,3]))
                        .frame(width: CGFloat(donor.count)*k).offset(x: CGFloat(donor.lowerBound-offset)*k)
                }
                Rectangle().fill(tint.opacity(0.13)).frame(width: right-left).offset(x: left)
                SelectionFades(region: region.selecting(selection), offset: offset, scale: k)
                    .allowsHitTesting(false)
                ForEach([left,right], id: \.self) { edge in
                    Rectangle().fill(tint).frame(width: 2).offset(x: edge-1)
                    RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 9,height: 16).offset(x: edge-4.5)
                }
                if !blocked {
                    fadeGrip(leftSide: true, k: k)
                    fadeGrip(leftSide: false, k: k)
                }
                if !s.playing, let cue = s.cue {
                    Rectangle().fill(.white).frame(width: 1.5).offset(x: CGFloat(cue-offset)*k)
                }
                if s.playing && s.positions[track.id] != UInt64.max {
                    let position = Int(s.positions[track.id])
                    let frame = playing.reverse ? playing.end-1-position : playing.start+position
                    Rectangle().fill(.white).frame(width: 1.5).offset(x: CGFloat(frame-offset)*k)
                }
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .clipped().contentShape(Rectangle())
            .gesture(waveGesture(k: k, left: left, right: right))
        }.frame(minHeight: 124, maxHeight: .infinity)
    }
    // Stagger the two grips so they stay reachable even when the fades meet.
    func grip(_ leftSide: Bool, _ k: CGFloat) -> CGPoint {
        let r = region.selecting(selection)
        let frames = leftSide != r.reverse ? r.fadeIn : r.fadeOut
        let edge = leftSide ? r.start : r.end
        let distance = max(7, CGFloat(frames)*k)
        return CGPoint(x: CGFloat(edge-offset)*k + (leftSide ? distance : -distance), y: leftSide ? 24 : 42)
    }

    func fadeGrip(leftSide: Bool, k: CGFloat) -> some View {
        let point = grip(leftSide, k)
        return Circle().fill(.orange).frame(width: 12, height: 12)
            .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
            .offset(x: point.x-6, y: point.y-6)
            .help(leftSide != region.reverse ? "Drag to set fade in" : "Drag to set fade out")
    }

    func waveGesture(k: CGFloat, left: CGFloat, right: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { drag in
            guard !s.playing else { return }
            let x = drag.startLocation.x
            if anchor == nil {
                anchor = min(n-8,max(0,offset+Int((x/k).rounded())))
                if !blocked {
                    fadeSide = [true,false].first { side in
                        let point = grip(side, k)
                        return abs(x-point.x) <= 9 && abs(drag.startLocation.y-point.y) <= 9
                    }
                }
                if fadeSide == nil {
                    if abs(x-left) <= 7 && abs(x-left) <= abs(x-right) {
                        anchor = selection.upperBound
                        grabbedEdge = true
                    } else if abs(x-right) <= 7 {
                        anchor = selection.lowerBound
                        grabbedEdge = true
                    }
                }
            }
            guard let a = anchor else { return }
            if let side = fadeSide {
                guard !blocked, drag.translation.width != 0 || fadeDraft != nil else { return }
                var draft = track.region
                let key: WritableKeyPath<Region, Int> = side != draft.reverse ? \.fadeIn : \.fadeOut
                let delta = Int((drag.translation.width/k).rounded()) * (side ? 1 : -1)
                let initial = draft.selecting(selection)[keyPath: key]
                draft[keyPath: key] = min(draft.length, selection.count, max(0,initial+delta))
                fadeDraft = draft
                return
            }
            guard drag.translation.width != 0 else { return }
            let b = min(n,max(0,offset+Int((drag.location.x/k).rounded())))
            let start = min(n-8,min(a,b))
            selection = start..<max(start+8,max(a,b))
        }.onEnded { drag in
            defer { anchor = nil; fadeSide = nil; grabbedEdge = false; fadeDraft = nil }
            guard !s.playing, anchor != nil else { return }
            if let draft = fadeDraft {
                s.apply(draft)
            } else if !grabbedEdge && fadeSide == nil && drag.translation.width == 0 {
                s.cue = min(n-1,max(0,offset+Int((drag.location.x/k).rounded())))
            }
        }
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
        }.background(.black.opacity(0.4))
    }
}

// Moving a selection only redraws this overlay, leaving the stereo trace cached.
private struct SelectionFades: View {
    let region: Region
    let offset: Int
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            func x(_ frame: Int) -> CGFloat { CGFloat(frame-offset)*scale }
            let left = region.reverse ? region.fadeOut : region.fadeIn
            let right = region.reverse ? region.fadeIn : region.fadeOut
            for (edge, length) in [(region.start, left), (region.end, -right)] where length != 0 {
                var fade = Path()
                fade.move(to: CGPoint(x: x(edge), y: size.height))
                fade.addLine(to: CGPoint(x: x(edge+length), y: 0))
                fade.addLine(to: CGPoint(x: x(edge), y: 0))
                fade.closeSubpath()
                context.fill(fade, with: .color(.black.opacity(0.45)))
                context.stroke(fade, with: .color(.orange), lineWidth: 1.5)
            }
        }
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

struct TakePreview: View {
    @ObservedObject var s: Session
    let url: URL
    var body: some View {
        HStack {
            Button(s.takePreview == url ? "Stop" : "Listen") { s.hear(url: url) }
            if s.extensions.contains(where: { $0.filename == url.lastPathComponent && $0.plan.wrap }) {
                Button("Join ×3") { s.hear(url: url, seam: true) }
                    .help("Listen to the end followed by the opening three times")
            }
        }.disabled(!s.ready)
    }
}

private struct ExtendPanel: View {
    @ObservedObject var s: Session
    let track: Track
    @Binding var selection: Range<Int>
    var plan: ExtensionPlan { track.plan }

    func binding<T>(_ key: WritableKeyPath<ExtensionPlan,T>) -> Binding<T> {
        Binding(get: { plan[keyPath: key] }, set: { value in
            guard var next = s.current?.plan, s.selected == track.id else { return }
            next[keyPath: key] = value
            s.setPlan(next)
        })
    }

    func markButton(_ event: Bool) -> some View {
        let mark = SourceMark(selection, event: event)
        return Button(event ? "+ Event" : "+ Background") {
            binding(\.marks).wrappedValue = plan.marks + [mark]
        }.foregroundStyle(event ? Color.orange : sea)
            .disabled(!mark.valid(frames: track.clip.count) || selection.lowerBound < track.region.start ||
                      selection.upperBound > track.region.end || plan.marks.contains(mark) || plan.marks.count >= 256)
    }

    var marks: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Drag over steady background (≥ 0.5 s) inside the playback region. Mark events separately to exclude them from the bed.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { markButton(false); markButton(true) }
            ForEach(plan.marks.indices, id: \.self) { i in
                let mark = plan.marks[i]
                HStack {
                    Button {
                        selection = mark.range
                    } label: {
                        Text(mark.event ? "Event" : "Bed").foregroundStyle(mark.event ? Color.orange : sea)
                        Text(seconds(mark.start) + " – " + seconds(mark.end)).monospacedDigit()
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { var list = plan.marks; list.remove(at: i); binding(\.marks).wrappedValue = list }
                        label: { Image(systemName: "xmark") }.help("Remove mark")
                }
            }
        }
    }

    var variation: some View {
        VStack(alignment: .leading) {
            Text("Event variation").font(.headline)
            Stepper("Min wait  \(Int(plan.minWait)) s", value: binding(\.minWait), in: 0...(plan.maxWait-1))
            Stepper("Max wait  \(Int(plan.maxWait)) s", value: binding(\.maxWait), in: (plan.minWait+1)...300)
            Text("Level  −\(Int(plan.level)) to 0 dB")
            Slider(value: binding(\.level), in: 0...12, step: 1)
            Text("Pan  ±\(Int((plan.pan*100).rounded()))%")
            Slider(value: binding(\.pan), in: 0...1, step: 0.01)
            Text("Speed  ±\(Int((plan.speed*100).rounded()))%")
            Slider(value: binding(\.speed), in: 0...0.1, step: 0.01)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Procedural extension").font(.headline)
            Text("Uses repaired audio at original speed, before fades, reverse and mix.").foregroundStyle(.secondary)
            marks
            Divider()
            HStack {
                Text("Total seconds")
                TextField("1–600", value: binding(\.seconds), format: .number.grouping(.never))
                Stepper("Duration", value: binding(\.seconds), in: 1...600).labelsHidden()
            }
            HStack {
                Text("Seed")
                TextField("Seed", value: binding(\.seed), format: .number.grouping(.never))
                Button { binding(\.seed).wrappedValue = .random(in: .min ... .max) }
                    label: { Image(systemName: "shuffle") }.help("New seed")
            }
            Toggle("Preserve opening", isOn: binding(\.preserve))
            if plan.preserve {
                Text("The final 100 ms of the region (yellow) blend into the new bed.").foregroundStyle(.secondary)
            }
            Toggle("Prepare loop", isOn: binding(\.wrap))
            Toggle("Four consecutive seeds", isOn: binding(\.batch))
            Button(plan.batch ? "Render four takes" : "Render take") { s.extend() }
                .buttonStyle(.borderedProminent).disabled(s.locked || !plan.marks.contains { !$0.event })
            if let record = s.extensions.first(where: { $0.lane == track.id && $0.source == track.output.name }),
               let url = s.projectTakes.first(where: { $0.lastPathComponent == record.filename }) {
                Text("Latest · \(record.plan.seconds) s · seed \(String(record.plan.seed))")
                HStack {
                    TakePreview(s: s, url: url)
                    Button("Add layer") { s.add([url]) }.disabled(s.locked || s.tracks.count == 8 || s.audition != nil)
                }
            }
            if plan.marks.contains(where: \.event) { Divider(); variation }
        }.controlSize(.small).font(.callout)
    }
}
