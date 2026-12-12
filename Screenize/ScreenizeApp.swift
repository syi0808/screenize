import AppKit
import SwiftUI

@main
enum ScreenizeMain {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let first = arguments.first, ["--agent", "--call", "--mcp", "--help", "--tools"].contains(first) {
            Task { exit(await Stdio().run(arguments)) }
            CFRunLoopRun()
        } else {
            StudioApp.main()
        }
    }
}

struct StudioApp: App {
    @StateObject private var model = StudioModel()

    var body: some Scene {
        Window("Screenize", id: "studio") {
            StudioView(model: model)
                .onOpenURL { model.open($0) }
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands { StudioCommands(model: model) }

        MenuBarExtra("Screenize", systemImage: model.isRecording ? "stop.circle.fill" : "rectangle.dashed.badge.record") {
            StatusMenu(model: model)
        }
    }
}

private struct StatusMenu: View {
    @ObservedObject var model: StudioModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Screenize") {
            openWindow(id: "studio")
            model.bringForward()
        }
        if model.isRecording {
            Text("\(model.captureTitle)  \(model.timer.timecode)")
            if !model.isReplaying { Button(model.paused ? "Resume" : "Pause") { model.pause() } }
            Button(model.isReplaying ? "Cancel Replay" : "Stop and Save") { model.stop() }
        }
        Divider()
        Button("Quit Screenize") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q").disabled(model.busy)
    }
}

private struct StudioCommands: Commands {
    @ObservedObject var model: StudioModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Group {
                Button("New Project…") { model.create() }.keyboardShortcut("n")
                Button("Open Project…") { model.openPanel() }.keyboardShortcut("o")
                Button("Import Movie…") { model.importPanel() }.keyboardShortcut("i")
                Divider()
                Button("Reload Project") { model.reload() }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.project == nil)
                Button("Show Project in Finder") { model.revealProject() }.disabled(model.project == nil)
                Button("Close Project") { model.closeProject() }
                    .keyboardShortcut("w", modifiers: [.command, .shift]).disabled(model.project == nil)
            }.disabled(model.busy)
        }
        CommandGroup(after: .saveItem) {
            Button("Export Movie…") { model.export() }.keyboardShortcut("e").disabled(!model.canEdit)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo Edit") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
            Button("Redo Edit") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
        }
        CommandGroup(after: .sidebar) {
            Button("Toggle Sidebar") { model.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.control, .command]).disabled(model.project == nil)
            Button("Toggle Inspector") { model.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.option, .command]).disabled(model.project == nil)
            ForEach(Array(Inspector.allCases.enumerated()), id: \.offset) { index, pane in
                Button("Show \(pane.rawValue) Inspector") { model.show(pane) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)"))).disabled(model.project == nil)
            }
        }
        CommandMenu("Recording") {
            if model.isRecording {
                if !model.isReplaying {
                    Button(model.paused ? "Resume" : "Pause") { model.pause() }.keyboardShortcut("p")
                }
                Button(model.isReplaying ? "Cancel Replay" : "Stop and Save") { model.stop() }.keyboardShortcut("r")
            } else {
                Button("New Recording…") { model.configure(.direct) }.keyboardShortcut("r")
                Button("Rehearse…") { model.configure(.rehearsal) }
                Button("Replay and Record…") { model.configure(.replay) }.disabled(model.steps.isEmpty)
            }
            Divider()
            Button("Split Clip at Playhead") { model.split() }.keyboardShortcut("b").disabled(!model.canEdit)
        }
    }
}
