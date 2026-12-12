import SwiftUI

struct ScriptPanel: View {
    @ObservedObject var model: StudioModel
    @State private var draft: StepDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Scenario").font(.headline)
                Spacer()
                Text(Scenario.duration(model.steps).timecode).monospacedDigit().foregroundStyle(.secondary)
                Menu {
                    ForEach(Step.Kind.allCases, id: \.self) { kind in
                        Button(kind.title) {
                            let start = model.steps.isEmpty ? 0.5 : Scenario.duration(model.steps) + 0.3
                            draft = StepDraft(step: .draft(kind, at: start))
                        }
                    }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).frame(width: 38)
            }
            Text("Edit the next replay here. Recorded takes keep their original actions.").font(.caption).foregroundStyle(.secondary)
            if let take = model.take, !take.events.isEmpty {
                Button("Use actions from this take") { model.apply(Change(scenario: take.events)) }
            }
            if model.steps.isEmpty {
                Button("Rehearse in a window…") { model.configure(.rehearsal) }
            } else {
                Button("Replay & Record…") { model.configure(.replay) }.buttonStyle(.borderedProminent)
                if let problem = validation {
                    Label(problem, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Ink.coral)
                }
            }
            LazyVStack(spacing: 7) {
                ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                    row(index, step)
                }
            }
        }
        .sheet(item: $draft) { selection in
            StepEditor(step: selection.step) { changed in
                var steps = model.steps
                if let index = selection.index, steps.indices.contains(index) { steps[index] = changed } else { steps.append(changed) }
                model.apply(Change(scenario: steps.sorted { $0.at < $1.at }))
            }
        }
    }

    private var validation: String? {
        do {
            try Scenario.validate(model.steps, forReplay: true)
            return nil
        } catch { return error.localizedDescription }
    }

    private func row(_ index: Int, _ step: Step) -> some View {
        HStack(spacing: 6) {
            Button {
                model.seek(step.at)
                draft = StepDraft(step: step, index: index)
            } label: {
                HStack(spacing: 9) {
                    Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit())
                        .foregroundStyle(step.needsText ? Ink.coral : Ink.mint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.needsText ? "Enter replacement text" : step.label ?? step.kind.title).lineLimit(1)
                        Text("\(step.at.timecode) · " + String(format: "%.2fs", step.length))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button("Jump to time") { model.seek(step.at) }
                Button("Move up") { move(index, -1) }.disabled(index == 0)
                Button("Move down") { move(index, 1) }.disabled(index + 1 == model.steps.count)
                Button("Duplicate") {
                    var duplicate = step
                    duplicate.at = step.end + 0.1
                    draft = StepDraft(step: duplicate)
                }
                Divider()
                Button("Remove", role: .destructive) {
                    var steps = model.steps
                    steps.remove(at: index)
                    model.apply(Change(scenario: steps))
                }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).frame(width: 30)
        }
        .padding(10)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 7))
    }

    private func move(_ index: Int, _ delta: Int) {
        model.apply(Change(scenario: Scenario.move(model.steps, from: index, to: index + delta)))
    }
}

private struct StepDraft: Identifiable {
    let id = UUID()
    var step: Step
    var index: Int?
}

extension Step.Kind {
    var title: String {
        switch self {
        case .rightClick: return "Right click"
        case .doubleClick: return "Double click"
        case .text: return "Type text"
        case .key: return "Press key"
        case .focus: return "Camera focus"
        default: return rawValue.capitalized
        }
    }
}

private struct StepEditor: View {
    @State var step: Step
    var apply: (Step) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Scenario step").font(.title2.weight(.semibold))
            Picker("Action", selection: Binding(get: { step.kind }, set: { kind in
                step = Step.draft(kind, at: step.at)
            })) {
                ForEach(Step.Kind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
            }
            TextField("Label (optional)", text: Binding(get: { step.label ?? "" }, set: { step.label = $0.isEmpty ? nil : $0 }))
            HStack {
                Text("Start (s)")
                number($step.at)
                Spacer()
                Text("Length (s)")
                number(Binding(get: { step.length }, set: { step.duration = $0 }))
            }
            if step.kind.usesPoint {
                Text("Target").font(.headline)
                PointControl(point: Binding(get: { step.point ?? .middle }, set: { step.point = $0; step.area = nil }))
            }
            if step.kind == .drag {
                Text("Destination").font(.headline)
                PointControl(point: Binding(get: { step.to ?? .middle }, set: { step.to = $0 }))
            }
            if step.kind == .scroll {
                HStack {
                    Text("Scroll pixels (+ up, − down)")
                    TextField("Delta", value: Binding(get: { step.delta ?? 0 }, set: { step.delta = $0 }), format: .number)
                }
            }
            if step.kind == .text {
                TextField("Demo text", text: Binding(get: { step.text ?? "" }, set: { step.text = $0 }))
                Text("This text is saved and typed on replay. Use sample values.").font(.caption).foregroundStyle(.secondary)
            }
            if step.kind == .key {
                Picker("Key", selection: Binding(get: { step.key ?? "return" }, set: { step.key = $0 })) {
                    ForEach(Scenario.keyCodes.keys.sorted(), id: \.self) { key in Text(key.capitalized).tag(key) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Step") { apply(step); dismiss() }.buttonStyle(.borderedProminent)
                    .disabled((try? Scenario.validate([step])) == nil)
            }
        }.frame(width: 380).padding(24)
    }
}
