import AppKit
import SwiftUI

struct StudioView: View {
    @ObservedObject var model: StudioModel
    @Environment(\.scenePhase) private var phase
    @State private var dropTarget = false

    var body: some View {
        Group {
            if let project = model.project {
                Workspace(model: model)
                    .navigationTitle(project.name)
                    .navigationSubtitle(model.takeDescription)
                    .toolbar { EditorToolbar(model: model) }
                    .frame(minWidth: 800, minHeight: 530)
            } else {
                WelcomeView(model: model)
                    .navigationTitle("Screenize")
                    .frame(minWidth: 750, minHeight: 480)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if dropTarget {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            return model.receive(url)
        } isTargeted: { dropTarget = $0 && !model.busy }
        .sheet(item: $model.setup) { mode in CaptureSheet(model: model, mode: mode) }
        .sheet(item: $model.progress) { task in
            OperationSheet(operation: task) { model.cancelExport() }
        }
        .alert("Screenize", isPresented: Binding(get: { model.errorMessage != nil && model.progress == nil },
                                                 set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .onChange(of: phase) { phase in
            if phase == .active && model.setup == nil && NSApp.keyWindow?.sheetParent == nil {
                model.reload()
            }
        }
    }
}

private struct EditorToolbar: ToolbarContent {
    @ObservedObject var model: StudioModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.toggleSidebar() } label: { Label("Toggle Sidebar", systemImage: "sidebar.left") }
                .help("Show or hide takes (⌃⌘S)")
        }
        if model.isRecording {
            ToolbarItem(placement: .principal) {
                Label("\(model.captureTitle)  \(model.timer.timecode)", systemImage: model.paused ? "pause.circle" : "record.circle")
                    .labelStyle(.titleAndIcon).foregroundStyle(model.paused ? Color.orange : .red)
                    .monospacedDigit().fontWeight(.medium)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !model.isReplaying {
                    Button { model.pause() } label: {
                        Label(model.paused ? "Resume" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill")
                    }
                }
                Button { model.stop() } label: {
                    Label(model.isReplaying ? "Cancel Replay" : "Stop and Save", systemImage: "stop.fill")
                }.tint(.red).labelStyle(.titleAndIcon)
            }
        } else {
            ToolbarItemGroup {
                Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!model.canUndo).help("Undo edit (⌘Z)")
                Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.canRedo).help("Redo edit (⇧⌘Z)")
            }
            ToolbarItemGroup {
                Button { model.importPanel() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .help("Import a movie (⌘I)")
                Menu {
                    Button("New Recording…") { model.configure(.direct) }
                    Button("Rehearse…") { model.configure(.rehearsal) }
                    Button("Replay and Record…") { model.configure(.replay) }.disabled(model.steps.isEmpty)
                } label: {
                    Label("Record", systemImage: "record.circle").foregroundStyle(.red)
                } primaryAction: {
                    model.configure(.direct)
                }
                .labelStyle(.titleAndIcon).help("New recording (⌘R)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.export() } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .labelStyle(.titleAndIcon).disabled(!model.canEdit).help("Export movie (⌘E)")
            }
        }
        ToolbarItem {
            Button { model.toggleInspector() } label: { Label("Toggle Inspector", systemImage: "sidebar.right") }
                .help("Show or hide inspector (⌥⌘I)")
        }
    }
}

enum StudioOperation: String, Identifiable {
    case importing = "Importing movie…"
    case starting = "Starting capture…"
    case saving = "Saving take…"
    case exporting = "Exporting movie…"

    var id: Self { self }
}

private struct OperationSheet: View {
    let operation: StudioOperation
    let cancel: () -> Void
    @State private var cancelling = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(cancelling ? "Cancelling…" : operation.rawValue).font(.headline)
            ProgressView().progressViewStyle(.linear)
            if operation == .exporting {
                HStack {
                    Spacer()
                    Button("Cancel") { cancelling = true; cancel() }.disabled(cancelling).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(24).frame(width: 360)
        .interactiveDismissDisabled()
    }
}
