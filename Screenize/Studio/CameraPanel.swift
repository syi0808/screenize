import SwiftUI

struct CameraPanel: View {
    @ObservedObject var model: StudioModel
    let take: Take
    @State private var draft: FocusDraft?

    private var settings: CameraSettings { take.edit.camera }

    var body: some View {
        Form {
            Section("Camera") {
                Toggle("Auto Zoom", isOn: Binding(get: { settings.automatic }, set: { new in
                    model.edit { $0.camera.automatic = new }
                })).toggleStyle(.switch)
                Group {
                    ValueSlider(title: "Maximum Zoom", value: settings.strength, range: 1...4, unit: "×") { amount in
                        model.edit { $0.camera.strength = amount }
                    }
                    ValueSlider(title: "Hold", value: settings.hold, range: 0.4...6, unit: " s") { amount in
                        model.edit { $0.camera.hold = amount }
                    }
                }.disabled(!settings.automatic)
            }
            Section {
                Button {
                    model.halt()
                    let start = min(model.position, max(0, model.duration - 0.5))
                    let end = settings.manual.first { $0.start > start }?.start ?? model.duration
                    draft = FocusDraft(focus: Focus(start: start, end: min(start + 2, end),
                                                    center: model.plan.sample(at: start).center, zoom: settings.strength))
                } label: { Label("Add at Playhead…", systemImage: "plus") }
                ForEach(Array(settings.manual.enumerated()), id: \.offset) { index, shot in
                    HStack {
                        shotButton(shot, index: index)
                        Button(role: .destructive) { model.edit { $0.camera.manual.remove(at: index) } } label: {
                            Label("Remove Region", systemImage: "trash")
                        }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
            } header: { Text("Manual Regions") } footer: {
                Text("Manual regions override auto zoom. Use 1× to hold the full frame.").font(.caption)
            }
            if settings.automatic {
                Section("Automatic Shots (\(model.plan.automatic.count))") {
                    if model.plan.automatic.isEmpty {
                        Text("Record clicks to generate shots, or add a manual region.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.plan.automatic.enumerated()), id: \.offset) { _, shot in
                        shotButton(shot, index: nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $draft) { selection in
            FocusEditor(model: model, focus: selection.focus, index: selection.index)
        }
    }

    private func shotButton(_ focus: Focus, index: Int?) -> some View {
        Button {
            model.halt()
            model.seek(focus.start)
            draft = FocusDraft(focus: focus, index: index)
        } label: {
            HStack {
                Image(systemName: "viewfinder").foregroundStyle(index == nil ? Color.purple : .indigo)
                Text(focus.start.timecode)
                Spacer()
                Text(String(format: "%.2f×", focus.zoom)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle()).monospacedDigit()
        }
        .buttonStyle(.plain).help(index == nil ? "Customize this shot as a manual region" : "Edit manual region")
    }
}

private struct FocusDraft: Identifiable {
    let id = UUID()
    var focus: Focus
    var index: Int?
}

struct FocusEditor: View {
    @ObservedObject var model: StudioModel
    @State var focus: Focus
    let index: Int?
    @Environment(\.dismiss) private var dismiss

    private var proposed: CameraSettings? {
        guard var settings = model.take?.edit.camera else { return nil }
        if let index {
            guard settings.manual.indices.contains(index) else { return nil }
            settings.manual.remove(at: index)
        }
        settings.manual.append(focus)
        settings.manual.sort { $0.start < $1.start }
        guard (try? settings.validate(duration: model.duration)) != nil else { return nil }
        return settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Manual Zoom").font(.title2.weight(.semibold))
            HStack(spacing: 32) {
                number("From (s)", $focus.start)
                number("To (s)", $focus.end)
            }
            PointControl(model: model, point: $focus.center, time: focus.start, zoom: focus.zoom)
            HStack {
                Slider(value: $focus.zoom, in: 1...5, step: 0.05) { Text("Zoom") }
                Text(String(format: "%.2f×", focus.zoom)).monospacedDigit().frame(width: 58)
            }
            if proposed == nil {
                Label("Choose a range inside \(model.duration.timecode) that doesn’t overlap another manual region.",
                      systemImage: "exclamationmark.triangle").font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let proposed else { return }
                    if model.edit({ $0.camera = proposed }) { dismiss() }
                }.keyboardShortcut(.defaultAction).disabled(proposed == nil)
            }
        }.padding(22).frame(width: 490)
    }
}

struct PointControl: View {
    @ObservedObject var model: StudioModel
    @Binding var point: NormalizedPoint
    let time: Double
    var zoom: Double?
    var sourceTime = false

    private var frameTime: Double {
        guard let take = model.take else { return 0 }
        let mapped = ClipPosition.resolve(time, in: take.edit.clips)?.sourceTime ?? 0
        return min(sourceTime ? max(0, time) : mapped, max(0, take.duration - 1 / 30))
    }

    var body: some View {
        VStack(spacing: 10) {
            Color.clear.aspectRatio(model.outputSize, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        let size = geo.size
                        ZStack(alignment: .topLeading) {
                            SourceStill(url: model.take.flatMap(model.mediaURL), time: frameTime, size: 960)
                            if let zoom {
                                let view = Viewport(center: point, zoom: zoom)
                                let rect = CGRect(x: (view.center.x - view.span / 2) * size.width,
                                                  y: (1 - view.center.y - view.span / 2) * size.height,
                                                  width: view.span * size.width, height: view.span * size.height)
                                Path { path in
                                    path.addRect(CGRect(origin: .zero, size: size))
                                    path.addRect(rect)
                                }.fill(.black.opacity(0.52), style: FillStyle(eoFill: true))
                                Path(rect).stroke(.white, lineWidth: 2)
                            }
                            Circle().fill(.tint).overlay { Circle().stroke(.white, lineWidth: 2) }
                                .frame(width: 14, height: 14).shadow(radius: 3)
                                .position(x: point.x * size.width, y: (1 - point.y) * size.height)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                            point = NormalizedPoint(x: (event.location.x / size.width).bounded(0, 1),
                                                    y: (1 - event.location.y / size.height).bounded(0, 1))
                        })
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: .infinity, maxHeight: 270)
            HStack(spacing: 32) {
                number("X", $point.x)
                number("Y", $point.y)
            }
        }
    }
}
