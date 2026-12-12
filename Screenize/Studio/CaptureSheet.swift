import AppKit
import SwiftUI

struct CaptureSheet: View {
    @ObservedObject var model: StudioModel
    @State var mode: CaptureMode
    @State private var sources: [CaptureSource] = []
    @State private var selected = ""
    @State private var systemAudio = false
    @State private var mic = false
    @State private var fps = 30
    @State private var error: String?
    @State private var loading = true
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    private var choices: [CaptureSource] {
        sources.filter { mode == .direct || $0.window != nil }
    }

    private var source: CaptureSource? { choices.first { $0.id == selected } }

    private var scriptError: String? {
        guard mode == .replay else { return nil }
        do {
            try Scenario.validate(model.steps, forReplay: true)
            return nil
        } catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New take").font(.title2.bold())
            Picker("Mode", selection: $mode) {
                Text("Direct").tag(CaptureMode.direct)
                Text("Rehearsal").tag(CaptureMode.rehearsal)
                Text("Replay").tag(CaptureMode.replay)
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: mode) { _ in selectFirst() }
            HStack {
                Picker("Source", selection: $selected) {
                    if choices.isEmpty { Text(loading ? "Loading…" : "No source").tag("") }
                    ForEach(choices) { source in Text(source.name).lineLimit(1).tag(source.id) }
                }
                IconButton("arrow.clockwise", "Refresh sources") { Task { await refresh() } }
            }
            if let error {
                Text(error).foregroundStyle(Ink.coral)
                Button("Screen Recording Settings…") { settings("ScreenCapture") }
            }
            HStack {
                Toggle("System audio", isOn: $systemAudio)
                if #available(macOS 15, *) { Toggle("Microphone", isOn: $mic) }
                Spacer()
                Picker("Rate", selection: $fps) { Text("30 fps").tag(30); Text("60 fps").tag(60) }.frame(width: 126)
            }
            Divider()
            if mode == .replay {
                Text("\(model.steps.count) steps · \(Scenario.duration(model.steps).timecode)").font(.headline)
                Text("Reset the target window to its starting state. Escape interrupts replay.").foregroundStyle(.secondary)
                if let scriptError { Text(scriptError).foregroundStyle(Ink.coral) }
                if !AXIsProcessTrusted() { Button("Accessibility Settings…") { settings("Accessibility") } }
            } else if mode == .rehearsal {
                Text("Rehearse one window. Saving replaces the script and keeps earlier takes. Typing creates empty text steps.")
                if !CGPreflightListenEventAccess() && !AXIsProcessTrusted() {
                    Button("Allow input monitoring for typing markers…") { settings("ListenEvent") }
                }
            } else {
                Text("Capture the selected display or window. Stop from the Screenize menu bar icon.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .replay ? "Review Replay…" : "Start Recording") {
                    if mode == .replay { confirming = true } else { start() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(source == nil || scriptError != nil || loading)
            }
        }
        .frame(width: 450, alignment: .leading)
        .padding(24)
        .task { await refresh() }
        .alert("Replay in \(source?.name ?? "window")?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Replay & Record") { start() }
        } message: {
            Text("This will send real clicks and keystrokes to \(source?.bundle ?? "the selected app"). Review all \(model.steps.count) steps in Script before continuing.")
        }
    }

    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func start() {
        guard let source else { return }
        model.begin(CaptureOptions(sourceID: selected, mode: mode, systemAudio: systemAudio,
                                   microphone: mic, fps: fps, expectedBundle: source.bundle))
    }

    private func selectFirst() {
        if source == nil { selected = choices.first?.id ?? "" }
    }

    private func refresh() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            sources = try await SourceCatalog.fetch(requestAccess: true).sources
            selectFirst()
        } catch { self.error = error.localizedDescription }
    }
}
