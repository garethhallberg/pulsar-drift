import SwiftUI

struct Tutorials: View {
    @State private var page = 0
    private let lessons: [(String, String, [(String, String)])] = [
        ("Crop", "Keep a piece of a recording", [
            ("Open the waveform", "Select a layer. Click Edit waveform, then Sample at the top right. If you already created a new layer, use that one."),
            ("Mark the part to keep", "Drag across the waveform. Click Fit selection, then adjust either coloured edge. The Start and End fields show the exact stereo frames."),
            ("Listen", "Press Space for one pass or Loop selection to repeat. A click places a white playhead without changing the selection. Click the × beside its time to clear it."),
            ("Fine-tune", "Use the Selection menu to nudge either edge by one frame. Stop playback, then drag the orange circles to adjust fades. Long fades can overlap and quieten a short cut."),
            ("Apply the crop", "Click Crop to selection (⌘T). Dimmed audio stays available. Press ⌘Z to undo or ⌘S to save the project. For a standalone WAV, choose Export → Selection.")
        ]),
        ("Layers", "Try another version", [
            ("Make a copy", "Stop playback. In Layers, select a row and click Duplicate. The copy starts with the same mix, loop, repairs and extension settings."),
            ("Name it", "Click Rename and enter a useful label. Your original audio file keeps its name."),
            ("Compare", "Use S to solo a version or M to mute it. Both copies can play together, so check their levels before pressing Space."),
            ("Return to an edit", "Reopen Edit waveform to resume the selection, zoom and playhead for that layer during this session.")
        ]),
        ("Extend", "Build a longer bed", [
            ("Choose a source", "Click Extend on a layer. Drag across at least half a second of steady sound and click + Background."),
            ("Separate distinctive sounds", "Select a passing vehicle or other event and click + Event. Leave half a second of continuous background outside the events."),
            ("Render a take", "Set the total seconds and seed. Preserve opening keeps the source region with a 100 ms transition. Prepare loop blends the end towards the opening."),
            ("Listen and save", "Click Render take, then Listen. Use Join ×3 on prepared loops. Add layer brings the result into the scene. Press ⌘S to keep the take in your project.")
        ]),
        ("Export", "Save a sample or scene", [
            ("Choose the source", "Click Export (⌘E). Selection saves highlighted audio, Layer prints its playback region and Scene mixes all active layers for the chosen duration."),
            ("Check timing", "Keep Bake loop crossfade off for a full pass. Baking a loop shortens it by the overlap. Selection and Layer include speed, reverse and fades."),
            ("Choose a destination", "Click Export WAV to save a file. Alternatively, enable Save in sample library, give it a name and click Save sample. Open the library with ⌘L.")
        ])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Tutorial", selection: $page) {
                ForEach(lessons.indices, id: \.self) { i in Text(lessons[i].0).tag(i) }
            }.pickerStyle(.segmented).labelsHidden()
            Text(lessons[page].1).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(lessons[page].2.indices, id: \.self) { i in
                        let step = lessons[page].2[i]
                        HStack(alignment: .top, spacing: 12) {
                            Text(String(i+1)).font(.headline).foregroundStyle(ink)
                                .frame(width: 24,height: 24).background(sea, in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.0).font(.headline)
                                Text(step.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.id(page)
        }.padding(24).frame(minWidth: 430, minHeight: 340).background(ink).tint(sea)
    }
}
