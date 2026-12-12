import SwiftUI

struct InspectorPanel: View {
    @ObservedObject var model: StudioModel
    @State private var focusDraft: FocusDraft?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $model.inspector) {
                ForEach(Inspector.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if model.inspector == .script {
                        ScriptPanel(model: model)
                    } else if let take = model.take {
                        if model.inspector == .edit {
                            clips(take)
                            Divider()
                            style(take.edit.style)
                        } else {
                            camera(take.edit.camera)
                        }
                    } else {
                        Text("Record or import a take to start editing.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .sheet(item: $focusDraft) { draft in
            FocusEditor(focus: draft.focus, duration: model.duration) { value in
                model.edit { edit in
                    if let index = draft.index { edit.camera.manual.remove(at: index) }
                    edit.camera.manual.append(value)
                    edit.camera.manual.sort { $0.start < $1.start }
                }
            }
        }
    }

    private func clips(_ take: Take) -> some View {
        let clips = take.edit.clips
        let index = min(model.selectedClip, clips.count - 1)
        let selected = clips[index]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Clips").font(.headline)
                Spacer()
                IconButton("scissors", "Split at playhead") { model.edit { $0.clips = try $0.split(at: model.position) } }
                IconButton("trash", "Remove selected clip") {
                    model.edit { $0.clips.remove(at: index) }
                }.disabled(clips.count == 1)
            }
            ForEach(Array(clips.enumerated()), id: \.offset) { offset, clip in
                Button {
                    model.selectedClip = offset
                    model.seek(clips.prefix(offset).reduce(0) { $0 + $1.duration })
                } label: {
                    HStack {
                        Text("\(offset + 1)").foregroundStyle(Ink.blue).fontWeight(.semibold)
                        Text("\(clip.start.timecode) – \(clip.end.timecode)").monospacedDigit()
                        Spacer()
                        Text(String(format: "%.2g×", clip.rate)).foregroundStyle(.secondary)
                    }
                    .font(.caption).padding(9)
                    .background(offset == index ? Ink.blue.opacity(0.15) : Ink.surface, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            HStack {
                IconButton("arrow.up", "Move earlier") { moveClip(index, -1) }.disabled(index == 0)
                IconButton("arrow.down", "Move later") { moveClip(index, 1) }.disabled(index == clips.count - 1)
                Spacer()
                Button("Reset cuts") {
                    model.edit { $0.clips = [Clip(start: 0, end: take.duration)] }
                }
            }
            ClipControls(clip: selected) { updated in
                model.edit { $0.clips[index] = updated }
            }.id("\(take.id)-\(index)-\(model.project?.revision ?? 0)")
        }
    }

    private func moveClip(_ index: Int, _ delta: Int) {
        model.edit { $0.clips.swapAt(index, index + delta) }
        model.selectedClip = index + delta
    }

    private func style(_ value: Style) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Canvas").font(.headline)
            Picker("Background", selection: Binding(get: { value.backdrop }, set: { new in model.edit { $0.style.backdrop = new } })) {
                ForEach(Backdrop.allCases, id: \.self) { color in Text(color.rawValue.capitalized).tag(color) }
            }
            ValueSlider(title: "Inset", value: value.inset * 100, range: 0...25, unit: "%") { amount in
                model.edit { $0.style.inset = amount / 100 }
            }
            ValueSlider(title: "Corners", value: value.corners * 100, range: 0...20, unit: "%") { amount in
                model.edit { $0.style.corners = amount / 100 }
            }
            Toggle("Click feedback", isOn: Binding(get: { value.clicks }, set: { new in model.edit { $0.style.clicks = new } }))
            Toggle("Mute audio", isOn: Binding(get: { value.muted }, set: { new in model.edit { $0.style.muted = new } }))
        }
    }

    private func camera(_ value: CameraSettings) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Toggle("Auto zoom", isOn: Binding(get: { value.automatic }, set: { new in model.edit { $0.camera.automatic = new } }))
                .toggleStyle(.switch).font(.headline)
            ValueSlider(title: "Maximum zoom", value: value.strength, range: 1...4, unit: "×") { amount in
                model.edit { $0.camera.strength = amount }
            }
            ValueSlider(title: "Hold", value: value.hold, range: 0.4...6, unit: "s") { amount in
                model.edit { $0.camera.hold = amount }
            }
            Divider()
            HStack {
                Text("Manual regions").font(.headline)
                Spacer()
                IconButton("plus", "Set zoom at playhead") {
                    let start = min(model.position, max(0, model.duration - 0.5))
                    focusDraft = FocusDraft(focus: Focus(start: start, end: min(start + 2, model.duration),
                                                         center: model.plan.sample(at: start).center, zoom: value.strength))
                }
            }
            Text("Manual regions take priority. Set zoom to 1× to hold the full frame.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(value.manual.enumerated()), id: \.offset) { index, shot in
                HStack {
                    shotButton(shot) { focusDraft = FocusDraft(focus: shot, index: index) }
                    IconButton("trash", "Remove region") { model.edit { $0.camera.manual.remove(at: index) } }
                }
            }
            Divider()
            Text("Automatic shots · \(model.plan.automatic.count)").font(.headline)
            ForEach(Array(model.plan.automatic.enumerated()), id: \.offset) { _, shot in
                shotButton(shot) { focusDraft = FocusDraft(focus: shot) }
            }
        }
    }

    private func shotButton(_ focus: Focus, action: @escaping () -> Void) -> some View {
        Button {
            model.seek(focus.start)
            action()
        } label: {
            HStack {
                Image(systemName: "viewfinder").foregroundStyle(Ink.violet)
                Text(focus.start.timecode)
                Spacer()
                Text(String(format: "%.2f×", focus.zoom))
                Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit()).padding(9).background(Ink.surface, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
    }
}

private struct ValueSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let unit: String
    let apply: (Double) -> Void
    @State private var pending: Double?

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2f", pending ?? value) + unit).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { pending ?? value }, set: { pending = $0 }), in: range) { editing in
                if !editing, let pending { apply(pending); self.pending = nil }
            }.controlSize(.small)
        }
    }
}

private struct ClipControls: View {
    @State var clip: Clip
    let apply: (Clip) -> Void

    var body: some View {
        VStack(spacing: 10) {
            LabeledContent("Source in (s)") { number($clip.start) }
            LabeledContent("Source out (s)") { number($clip.end) }
            LabeledContent("Speed (×)") { number($clip.rate) }
            Button("Apply clip") { apply(clip) }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

func number(_ binding: Binding<Double>) -> some View {
    TextField("", value: binding, format: .number.precision(.fractionLength(0...4)))
        .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 80)
}

private struct FocusDraft: Identifiable {
    let id = UUID()
    var focus: Focus
    var index: Int?
}

private struct FocusEditor: View {
    @State var focus: Focus
    let duration: Double
    let apply: (Focus) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Manual zoom").font(.title2.weight(.semibold))
            HStack { Text("From"); number($focus.start); Spacer(); Text("To"); number($focus.end) }
            PointControl(point: $focus.center)
            HStack { Text("Zoom"); Slider(value: $focus.zoom, in: 1...5); number($focus.zoom) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Apply") { apply(focus); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(focus.start < 0 || focus.end <= focus.start || focus.end > duration || !focus.center.valid)
            }
        }.padding(24).frame(width: 390)
    }
}

struct PointControl: View {
    @Binding var point: NormalizedPoint

    var body: some View {
        VStack {
            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Ink.canvas)
                    Path { path in
                        let x = point.x * geo.size.width
                        let y = (1 - point.y) * geo.size.height
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geo.size.height))
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }.stroke(Ink.blue.opacity(0.55))
                    Circle().stroke(Ink.blue, lineWidth: 2).frame(width: 16, height: 16)
                        .position(x: point.x * geo.size.width, y: (1 - point.y) * geo.size.height)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    point = NormalizedPoint(x: (event.location.x / geo.size.width).bounded(0, 1),
                                            y: (1 - event.location.y / geo.size.height).bounded(0, 1))
                })
            }.frame(height: 115)
            HStack { Text("X"); number($point.x); Spacer(); Text("Y"); number($point.y) }
        }
    }
}
