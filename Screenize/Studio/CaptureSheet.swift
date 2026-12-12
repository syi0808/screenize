import AppKit
import SwiftUI

struct CaptureSheet: View {
    @ObservedObject var model: StudioModel
    @State var mode: CaptureMode
    @State private var sources: [CaptureSource] = []
    @State private var selected: String?
    @State private var search = ""
    @State private var systemAudio = false
    @State private var mic = false
    @State private var fps = 30
    @State private var error: String?
    @State private var loading = true
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    private var choices: [CaptureSource] {
        sources.filter {
            (mode == .direct || $0.window != nil) &&
                (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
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
        VStack(alignment: .leading, spacing: 16) {
            Text("New Take").font(.title2.weight(.semibold))
            Picker("Mode", selection: $mode) {
                Text("Record").tag(CaptureMode.direct)
                Text("Rehearse").tag(CaptureMode.rehearsal)
                Text("Replay").tag(CaptureMode.replay)
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: mode) { _ in
                if source == nil || mode == .replay { selected = nil }
            }
            HStack {
                TextField(mode == .direct ? "Filter displays and windows" : "Filter windows", text: $search)
                    .textFieldStyle(.roundedBorder)
                Button { Task { await refresh() } } label: {
                    Label("Refresh Sources", systemImage: "arrow.clockwise")
                }.labelStyle(.iconOnly).disabled(loading).help("Refresh displays and windows")
            }
            sourceList
            HStack(spacing: 16) {
                Toggle("System Audio", isOn: $systemAudio)
                if #available(macOS 15, *) { Toggle("Microphone", isOn: $mic) }
                Spacer()
                Picker("Frame Rate", selection: $fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }.fixedSize()
            }
            Divider()
            guidance
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .replay ? "Review Replay…" : "Start Recording") {
                    if mode == .replay { confirming = true } else { start() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(source == nil || scriptError != nil || loading)
            }
        }
        .frame(width: 488, alignment: .leading)
        .padding(24)
        .task { await refresh() }
        .alert("Replay in \(source?.name ?? "window")?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Replay & Record") { start() }
        } message: {
            Text("This will send real clicks and keystrokes to \(source?.bundle ?? "the selected app"). "
                 + "Review all \(model.steps.count) steps in Script before continuing.")
        }
    }

    private var sourceList: some View {
        List(selection: $selected) {
            let displays = choices.filter { $0.window == nil }
            let windows = choices.filter { $0.window != nil }
            if !displays.isEmpty { Section("Displays") { rows(displays) } }
            if !windows.isEmpty { Section("Windows") { rows(windows) } }
        }
        .listStyle(.inset)
        .overlay {
            if loading {
                ProgressView().controlSize(.small)
            } else if let error {
                VStack(spacing: 12) {
                    Text(error).multilineTextAlignment(.center)
                    Button("Screen Recording Settings…") { settings("ScreenCapture") }
                }.padding()
            } else if choices.isEmpty {
                EmptyState(title: "No Sources", icon: "macwindow", message: "Try another search or refresh the list.")
            }
        }
        .frame(height: 218)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
    }

    private func rows(_ items: [CaptureSource]) -> some View {
        ForEach(items) { item in
            HStack(spacing: 10) {
                if let pid = item.process, let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: item.window == nil ? "display" : "macwindow").font(.title3).frame(width: 24, height: 24)
                }
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(Int(item.frame.width)) × \(Int(item.frame.height))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.vertical, 3).tag(item.id).help(item.name)
        }
    }

    @ViewBuilder private var guidance: some View {
        if mode == .replay {
            Text("\(model.steps.count) steps · \(Scenario.duration(model.steps).timecode)").font(.headline)
            Text("Reset the target window to its starting state. Escape interrupts replay.").foregroundStyle(.secondary)
            if let scriptError { Label(scriptError, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if !AXIsProcessTrusted() { Button("Accessibility Settings…") { settings("Accessibility") } }
        } else if mode == .rehearsal {
            Text("Rehearse one window. Saving replaces the script and keeps earlier takes. Typing creates empty text steps.")
            if !CGPreflightListenEventAccess() && !AXIsProcessTrusted() {
                Button("Input Monitoring Settings…") { settings("ListenEvent") }
            }
        } else {
            Text("Select a display or window. Stop and save from the Screenize menu bar icon.").foregroundStyle(.secondary)
        }
    }

    private func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func start() {
        guard let source else { return }
        model.begin(CaptureOptions(sourceID: source.id, mode: mode, systemAudio: systemAudio,
                                   microphone: mic, fps: fps, expectedBundle: source.bundle))
    }

    private func refresh() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            sources = try await SourceCatalog.fetch(requestAccess: true).sources
            if source == nil { selected = nil }
        } catch {
            sources = []
            selected = nil
            self.error = error.localizedDescription
        }
    }
}
