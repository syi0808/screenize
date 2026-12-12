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
        .defaultSize(width: 1280, height: 820)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { model.create() }.keyboardShortcut("n")
                Button("Open Project…") { model.openPanel() }.keyboardShortcut("o")
                Button("Import Movie…") { model.importPanel() }.keyboardShortcut("i")
                Button("Reload Project") { model.reload() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandGroup(after: .saveItem) {
                Button("Export Movie…") { model.export() }.keyboardShortcut("e").disabled(!model.canEdit)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Edit") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
                Button("Redo Edit") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
        }
        MenuBarExtra("Screenize", systemImage: model.isRecording ? "stop.circle.fill" : "rectangle.dashed.badge.record") {
            if model.isRecording {
                Button(model.isReplaying ? "Cancel Replay" : "Stop Recording") { model.stop() }
                if !model.isReplaying { Button(model.paused ? "Resume" : "Pause") { model.pause() } }
            } else {
                Button("Show Screenize") { model.bringForward() }
            }
            Divider()
            Button("Quit Screenize") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }
    }
}
