import AppKit
import AVKit
import SwiftUI

enum Ink {
    static let canvas = Color(red: 0.066, green: 0.070, blue: 0.085)
    static let panel = Color(red: 0.104, green: 0.112, blue: 0.134)
    static let surface = Color.white.opacity(0.06)
    static let border = Color.white.opacity(0.10)
    static let blue = Color(red: 0.41, green: 0.60, blue: 1)
    static let mint = Color(red: 0.37, green: 0.83, blue: 0.73)
    static let coral = Color(red: 1, green: 0.40, blue: 0.37)
    static let violet = Color(red: 0.69, green: 0.58, blue: 1)
}

struct IconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hover = false

    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(hover ? Ink.surface : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct StudioView: View {
    @ObservedObject var model: StudioModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let project = model.project {
                HStack(spacing: 0) {
                    takes(project).frame(width: 188)
                    Divider()
                    VStack(spacing: 0) {
                        viewer
                        transport
                        Divider()
                        TimelineStrip(model: model)
                    }
                    Divider()
                    InspectorPanel(model: model).frame(width: 282)
                }
                .disabled(model.busy)
            } else {
                welcome
            }
        }
        .background(Ink.panel)
        .frame(minWidth: 1040, minHeight: 670)
        .preferredColorScheme(.dark)
        .tint(Ink.blue)
        .overlay { progress }
        .sheet(item: $model.setup) { mode in CaptureSheet(model: model, mode: mode) }
        .alert("Screenize", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .onChange(of: scenePhase) { phase in
            if phase == .active && model.setup == nil { model.reload() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.dashed.badge.record").font(.title3).foregroundStyle(Ink.blue)
            Text("Screenize").font(.system(size: 15, weight: .semibold))
            if let project = model.project {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                Text(project.name).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRecording {
                Circle().fill(model.paused ? .orange : Ink.coral).frame(width: 9, height: 9)
                Text(model.isReplaying ? "Replay" : model.paused ? "Paused" : "Recording")
                Text(model.timer.timecode).monospacedDigit()
                if !model.isReplaying {
                    IconButton(model.paused ? "play.fill" : "pause.fill", "Pause or resume") { model.pause() }
                }
                Button(model.isReplaying ? "Cancel Replay" : "Stop & Save") { model.stop() }
                    .buttonStyle(.borderedProminent).tint(Ink.coral)
            } else {
                if let output = model.exported {
                    Button("Show Export") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                        .buttonStyle(.link)
                }
                IconButton("doc.badge.plus", "New project") { model.create() }
                IconButton("folder", "Open project") { model.openPanel() }
                if model.project != nil {
                    Divider().frame(height: 18)
                    IconButton("arrow.uturn.backward", "Undo") { model.undo() }.disabled(!model.canUndo)
                    IconButton("arrow.uturn.forward", "Redo") { model.redo() }.disabled(!model.canRedo)
                    Button { model.configure(.direct) } label: {
                        HStack { Circle().fill(Ink.coral).frame(width: 8, height: 8); Text("Record") }
                    }
                    .controlSize(.large)
                    Button { model.export() } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.canEdit)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .background(WindowDragArea())
    }

    private var welcome: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 82, height: 82)
            VStack(spacing: 7) {
                Text("Screenize").font(.system(size: 32, weight: .semibold))
                Text("Record a walkthrough or rehearse it one step at a time.").foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                startCard("record.circle", "Record", "Capture a display or window", Ink.coral) { model.configure(.direct) }
                startCard("list.number", "Rehearse", "Turn actions into a script", Ink.mint) { model.configure(.rehearsal) }
                startCard("film", "Import", "Edit an existing movie", Ink.blue) { model.importPanel() }
            }
            Button("Open a Screenize project…") { model.openPanel() }.buttonStyle(.link)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [Ink.panel, Ink.canvas], center: .center, startRadius: 70, endRadius: 510))
    }

    private func startCard(_ icon: String, _ title: String, _ detail: String, _ color: Color,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(color).padding(.bottom, 12)
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .frame(width: 182, alignment: .leading)
            .padding(20)
            .background(Ink.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ink.border))
        }
        .buttonStyle(.plain)
    }

    private func takes(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Takes").font(.headline)
                Text("\(project.takes.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                IconButton("plus", "Import a movie") { model.importPanel() }
            }
            .padding(.horizontal, 6)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(project.takes.enumerated()), id: \.element.id) { index, take in
                        let selected = take.id == project.activeID
                        Button {
                            if !selected { model.apply(Change(takeID: take.id)) }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: take.mode == .replay ? "repeat" : "film")
                                        .foregroundStyle(selected ? Ink.blue : .secondary)
                                    Text("Take \(index + 1)").fontWeight(.medium)
                                    Spacer()
                                    if selected { Image(systemName: "checkmark").foregroundStyle(Ink.blue) }
                                }
                                Text(take.source).lineLimit(1)
                                Text("\(take.mode.rawValue.capitalized) · \(take.duration.timecode)").monospacedDigit()
                            }
                            .font(.caption)
                            .padding(11)
                            .background(selected ? Ink.blue.opacity(0.16) : Ink.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .help(take.source)
                    }
                }
            }
            Divider()
            Button { model.configure(.rehearsal) } label: {
                Label("Rehearse", systemImage: "list.number").frame(maxWidth: .infinity)
            }
            Button { model.configure(.replay) } label: {
                Label("Replay & Record", systemImage: "repeat").frame(maxWidth: .infinity)
            }
            .disabled(model.steps.isEmpty)
        }
        .padding(12)
    }

    private var viewer: some View {
        ZStack {
            Ink.canvas
            if let error = model.previewError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if model.take != nil {
                PlayerView(player: model.player).aspectRatio(model.outputSize, contentMode: .fit)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4).padding(22)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.stack.badge.play").font(.system(size: 34)).foregroundStyle(Ink.blue)
                    Text("Start your first take").font(.title3.weight(.medium))
                    HStack {
                        Button("Record…") { model.configure(.direct) }.buttonStyle(.borderedProminent)
                        Button("Import Movie…") { model.importPanel() }
                    }
                    Button("Write a script") { model.inspector = .script }.buttonStyle(.link)
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 6) {
            Text(model.position.timecode).monospacedDigit().foregroundStyle(Ink.blue)
            Text("/  " + model.duration.timecode).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            IconButton("backward.end.fill", "Go to start") { model.seek(0) }
            IconButton(model.playing ? "pause.fill" : "play.fill", "Play or pause") { model.toggle() }
                .keyboardShortcut(.space, modifiers: [])
            IconButton("forward.end.fill", "Go to end") { model.seek(max(0, model.duration - 0.04)) }
            Spacer()
            Text(String(format: "%.2f×", model.plan.sample(at: model.position).zoom)).monospacedDigit().foregroundStyle(.secondary)
            IconButton("scissors", "Split clip at playhead") {
                model.edit { $0.clips = try $0.split(at: model.position) }
            }.keyboardShortcut("b")
        }
        .padding(.horizontal, 15)
        .frame(height: 46)
        .disabled(!model.canEdit)
    }

    @ViewBuilder private var progress: some View {
        if let text = model.progress {
            ZStack {
                Color.black.opacity(0.36)
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text(text)
                    if text.hasPrefix("Export") { Button("Cancel") { model.cancelExport() } }
                }
                .padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private struct WindowDragArea: NSViewRepresentable {
    final class Area: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ nsView: Area, context: Context) {}
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}
