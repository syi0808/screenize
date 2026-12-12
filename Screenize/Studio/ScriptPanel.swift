import SwiftUI

struct ScriptPanel: View {
    @ObservedObject var model: StudioModel
    @State private var draft: StepDraft?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Scenario").font(.headline)
                    Text("\(model.steps.count) steps  ·  \(Scenario.duration(model.steps).timecode)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    ForEach(Step.Kind.allCases, id: \.self) { kind in
                        Button {
                            let start = model.steps.isEmpty ? 0.5 : Scenario.duration(model.steps) + 0.3
                            present(.draft(kind, at: start))
                        } label: { Label(kind.title, systemImage: kind.icon) }
                    }
                } label: { Label("Add Step", systemImage: "plus") }
                .fixedSize()
            }.padding(16)
            Divider()
            List {
                ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                    row(index, step)
                }
            }
            .listStyle(.inset)
            .overlay {
                if model.steps.isEmpty {
                    EmptyState(title: "No Steps", icon: "list.bullet.rectangle",
                               message: "Rehearse in a window or add the first step above.")
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let take = model.take, !take.events.isEmpty {
                    Button("Use Actions from This Take") { model.apply(Change(scenario: take.events)) }
                        .buttonStyle(.link).disabled(model.steps == take.events)
                }
                if let problem = validation, !model.steps.isEmpty {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout)
                        .foregroundStyle(.primary, .orange).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Script edits affect the next replay. Existing takes keep their recorded actions.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Rehearse…") { model.configure(.rehearsal) }
                    Spacer()
                    Button("Replay & Record…") { model.configure(.replay) }
                        .buttonStyle(.borderedProminent).disabled(validation != nil)
                }
            }.padding(14)
        }
        .sheet(item: $draft) { selection in
            StepEditor(model: model, step: selection.step) { changed in
                var steps = model.steps
                if let index = selection.index {
                    guard steps.indices.contains(index), steps[index] == selection.step else { return false }
                    steps[index] = changed
                } else { steps.append(changed) }
                return model.apply(Change(scenario: steps.sorted { $0.at < $1.at }))
            }
        }
    }

    private func present(_ step: Step, at index: Int? = nil) {
        model.halt()
        model.seek(step.at)
        draft = StepDraft(step: step, index: index)
    }

    private var validation: String? {
        do {
            try Scenario.validate(model.steps, forReplay: true)
            return nil
        } catch { return error.localizedDescription }
    }

    private func row(_ index: Int, _ step: Step) -> some View {
        HStack(spacing: 8) {
            Button { present(step, at: index) } label: {
                HStack(spacing: 10) {
                    Image(systemName: step.needsText ? "exclamationmark.triangle" : step.kind.icon)
                        .foregroundStyle(step.needsText ? Color.orange : .accentColor).frame(width: 21)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.needsText ? "Enter replacement text" : step.label ?? step.kind.title).lineLimit(1)
                        Text("\(step.at.timecode) · " + String(format: "%.2f s", step.length))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(.vertical, 6).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu { actions(index, step) } label: {
                Label("Step Options", systemImage: "ellipsis.circle")
            }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.contextMenu { actions(index, step) }
    }

    @ViewBuilder private func actions(_ index: Int, _ step: Step) -> some View {
        Button("Edit Step…") { present(step, at: index) }
        Button("Jump to Time") { model.seek(step.at) }
        Divider()
        Button("Move Up") { move(index, -1) }.disabled(index == 0)
        Button("Move Down") { move(index, 1) }.disabled(index + 1 == model.steps.count)
        Button("Duplicate…") {
            var duplicate = step
            duplicate.at = step.end + 0.1
            present(duplicate)
        }
        Divider()
        Button("Delete", role: .destructive) {
            var steps = model.steps
            guard steps.indices.contains(index), steps[index] == step else { return }
            steps.remove(at: index)
            model.apply(Change(scenario: steps))
        }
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
        case .rightClick: return "Right Click"
        case .doubleClick: return "Double Click"
        case .text: return "Type Text"
        case .key: return "Press Key"
        case .focus: return "Camera Focus"
        default: return rawValue.capitalized
        }
    }

    var icon: String {
        switch self {
        case .click: return "cursorarrow.click"
        case .doubleClick: return "cursorarrow.click.2"
        case .rightClick: return "computermouse"
        case .text: return "text.cursor"
        case .key: return "keyboard"
        case .focus: return "viewfinder"
        case .wait: return "clock"
        case .drag: return "arrow.up.and.down.and.arrow.left.and.right"
        case .move: return "cursorarrow"
        case .scroll: return "arrow.up.arrow.down"
        }
    }
}

struct StepEditor: View {
    @ObservedObject var model: StudioModel
    @State var step: Step
    var apply: (Step) -> Bool
    @State private var destination = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scenario Step").font(.title2.weight(.semibold))
            HStack {
                Picker("Action", selection: Binding(get: { step.kind }, set: { kind in
                    step = Step.draft(kind, at: step.at)
                    destination = false
                })) {
                    ForEach(Step.Kind.allCases, id: \.self) { kind in
                        Label(kind.title, systemImage: kind.icon).tag(kind)
                    }
                }.fixedSize()
                TextField("Label (optional)", text: Binding(get: { step.label ?? "" }, set: { step.label = $0.isEmpty ? nil : $0 }))
            }
            HStack(spacing: 32) {
                number("Start (s)", $step.at)
                number("Length (s)", Binding(get: { step.length }, set: { step.duration = $0 }))
            }
            if step.kind.usesPoint {
                if step.kind == .drag {
                    Picker("Drag Position", selection: $destination) {
                        Text("Start").tag(false)
                        Text("Destination").tag(true)
                    }.pickerStyle(.segmented)
                } else {
                    Text("Target").font(.headline)
                }
                PointControl(model: model, point: point, time: step.at, sourceTime: true)
            }
            if step.kind == .scroll {
                LabeledContent("Scroll pixels (+ up, − down)") {
                    TextField("Delta", value: Binding(get: { step.delta ?? 0 }, set: { step.delta = $0 }), format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 96)
                }
            }
            if step.kind == .text {
                TextField("Demo text", text: Binding(get: { step.text ?? "" }, set: { step.text = $0 }))
                Text("This text is saved and typed on replay. Use sample values.").font(.callout).foregroundStyle(.secondary)
            }
            if step.kind == .key {
                Picker("Key", selection: Binding(get: { step.key ?? "return" }, set: { step.key = $0 })) {
                    ForEach(Scenario.keyCodes.keys.sorted(), id: \.self) { key in Text(key.capitalized).tag(key) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Step") { if apply(step) { dismiss() } }.keyboardShortcut(.defaultAction)
                    .disabled((try? Scenario.validate([step])) == nil)
            }
        }.frame(width: 448).padding(22)
    }

    private var point: Binding<NormalizedPoint> {
        if destination {
            return Binding(get: { step.to ?? .middle }, set: { step.to = $0 })
        }
        return Binding(get: { step.point ?? .middle }, set: { step.point = $0; step.area = nil })
    }
}
