import SwiftUI

struct InspectorPanel: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $model.inspector) {
                ForEach(Inspector.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).frame(height: 52)
            Divider()
            if model.inspector == .script {
                ScriptPanel(model: model)
            } else if let take = model.take {
                if model.inspector == .edit {
                    EditPanel(model: model, take: take)
                } else {
                    CameraPanel(model: model, take: take)
                }
            } else {
                EmptyState(title: "No Take Selected", icon: "slider.horizontal.3",
                           message: "Add a take to edit the video or switch to Script to plan a recording.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .disabled(model.busy)
    }
}

private struct EditPanel: View {
    @ObservedObject var model: StudioModel
    let take: Take

    private var clips: [Clip] { take.edit.clips }
    private var index: Int { min(model.selectedClip, clips.count - 1) }

    var body: some View {
        Form {
            Section("Clip") {
                Picker("Selection", selection: Binding(get: { index }, set: select)) {
                    ForEach(clips.indices, id: \.self) { offset in
                        Text("\(offset + 1) of \(clips.count)  ·  \(clips[offset].duration.timecode)").tag(offset)
                    }
                }
                ClipControls(original: clips[index], clip: clips[index], duration: take.duration) { updated in
                    model.edit { $0.clips[index] = updated }
                }
                .id("\(take.id)-\(index)-\(model.project?.revision ?? 0)")
                HStack {
                    Button { move(-1) } label: { Label("Move Earlier", systemImage: "arrow.left") }
                        .disabled(index == 0).help("Move clip earlier")
                    Button { move(1) } label: { Label("Move Later", systemImage: "arrow.right") }
                        .disabled(index + 1 >= clips.count).help("Move clip later")
                    Button { model.split() } label: { Label("Split", systemImage: "scissors") }.help("Split at playhead (⌘B)")
                    Button(role: .destructive) { model.edit { $0.clips.remove(at: index) } } label: {
                        Label("Delete Clip", systemImage: "trash")
                    }.disabled(clips.count < 2).help("Delete clip")
                    Spacer()
                    Button("Reset Cuts") { model.edit { $0.clips = [Clip(start: 0, end: take.duration)] } }
                        .disabled(clips == [Clip(start: 0, end: take.duration)])
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Section("Canvas") {
                Picker("Background", selection: binding(\.backdrop)) {
                    ForEach(Backdrop.allCases, id: \.self) { color in Text(color.rawValue.capitalized).tag(color) }
                }
                ValueSlider(title: "Inset", value: take.edit.style.inset * 100, range: 0...25, unit: "%") { amount in
                    model.edit { $0.style.inset = amount / 100 }
                }
                ValueSlider(title: "Corners", value: take.edit.style.corners * 100, range: 0...20, unit: "%") { amount in
                    model.edit { $0.style.corners = amount / 100 }
                }
                Toggle("Click Feedback", isOn: binding(\.clicks))
            }
            Section("Audio") {
                Toggle("Mute Audio", isOn: binding(\.muted))
            }
        }
        .formStyle(.grouped).toggleStyle(.switch)
    }

    private func binding<T>(_ path: WritableKeyPath<Style, T>) -> Binding<T> {
        Binding(get: { take.edit.style[keyPath: path] }, set: { new in model.edit { $0.style[keyPath: path] = new } })
    }

    private func select(_ offset: Int) {
        model.selectedClip = offset
        model.seek(model.take?.edit.clips.prefix(offset).reduce(0) { $0 + $1.duration } ?? 0)
    }

    private func move(_ delta: Int) {
        let target = index + delta
        if model.edit({ $0.clips.swapAt(index, target) }) { select(target) }
    }
}

private struct ClipControls: View {
    let original: Clip
    @State var clip: Clip
    let duration: Double
    let apply: (Clip) -> Void

    private var valid: Bool {
        clip.start >= 0 && clip.end <= duration + 0.00001 && clip.end - clip.start >= 0.01 && (0.25...4).contains(clip.rate)
    }

    var body: some View {
        number("Source In (s)", $clip.start)
        number("Source Out (s)", $clip.end)
        number("Speed (×)", $clip.rate)
        if clip != original {
            if !valid {
                Text("Use a range within \(duration.timecode) and a speed of 0.25× to 4×.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Revert") { clip = original }
                Spacer()
                Button("Apply Clip") { apply(clip) }.disabled(!valid).buttonStyle(.borderedProminent)
            }
        }
    }
}

struct ValueSlider: View {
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
            }
            .accessibilityLabel(title).controlSize(.small)
        }
    }
}

func number(_ title: String, _ binding: Binding<Double>) -> some View {
    LabeledContent(title) {
        TextField(title, value: binding, format: .number.precision(.fractionLength(0...4)))
            .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 86)
            .textFieldStyle(.roundedBorder)
    }
}
