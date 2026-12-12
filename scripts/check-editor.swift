import AppKit
import SwiftUI

/// Run against a synthetic movie. No recording permissions, apps or replay targets are needed.
@main
enum EditorCheck {
    @MainActor
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await exerciseEditor()
                print("Editor checks passed.")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        NSApplication.shared.run()
    }

    @MainActor
    static func exerciseEditor() async throws {
        guard CommandLine.arguments.count == 2 else { throw StudioError("Provide a test movie at least three seconds long.") }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let duration = try await Movie.inspect(source)
        try require(duration >= 3, "Expected at least three seconds of video.")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).screenize")
        let store = ProjectStore(url)
        try store.create(name: "Editor check")
        defer { try? FileManager.default.removeItem(at: url) }
        let steps = [Step.draft(.click, at: 1), Step.draft(.scroll, at: 2)]
        let initial = try store.add(media: source, duration: duration, events: steps, mode: .rehearsal, source: "Demo", revision: 0)
        let model = StudioModel()
        try require(model.receive(url) && model.take == initial.active, "Could not open the project.")
        let workspace = WorkspaceController(model: model)
        let window = NSWindow(contentViewController: workspace)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 1280, height: 800))
        workspace.view.layoutSubtreeIfNeeded()
        let items = workspace.splitViewItems
        try require(items.count == 3 && items.first?.behavior == .sidebar && items.last?.behavior == .inspector,
                    "Missing native sidebar or inspector.")
        items[2].isCollapsed = true
        model.show(.camera)
        try await Task.sleep(nanoseconds: 700_000_000)
        try require(model.inspector == .camera && !items[2].isCollapsed, "Inspector did not reopen.")
        model.seek(2)
        model.split()
        try require(model.selectedClip == 1 && model.take?.edit.clips.count == 2, "Split did not select the incoming clip.")
        model.undo()
        try require(model.take == initial.active, "Undo did not restore the take.")
        model.redo()
        try require(model.take?.edit.clips.count == 2, "Redo did not restore the split.")
        model.undo()
        model.show(.script)
        try require(model.apply(Change(scenario: [])), "Script change failed.")
        try require(model.steps.isEmpty && model.take == initial.active, "Script change affected the recording.")
        model.undo()
        try require(model.steps == steps, "Undo did not restore the script.")
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            for pane in Inspector.allCases {
                model.show(pane)
                try await Task.sleep(nanoseconds: 150_000_000)
                workspace.view.layoutSubtreeIfNeeded()
                try require(items.allSatisfy { $0.viewController.view.bounds.width > 0 }, "A pane has collapsed unexpectedly.")
            }
        }
        try require(model.errorMessage == nil && model.canPlay, model.errorMessage ?? "Missing movie.")
        model.preparePlayback()
        model.seek(1)
        try await Task.sleep(nanoseconds: 400_000_000)
        try require(model.player.currentItem != nil && model.position == 1, "Scrubbing did not attach a player item.")
        model.closeProject()
        // Let cancelled readers close their pipes before the test process exits.
        try await Task.sleep(nanoseconds: 400_000_000)
        try require(model.take == nil && model.project == nil && model.player.currentItem == nil, "Media remained after closing.")
        try require(!model.canUndo && !model.canRedo && model.position == 0, "Edit state remained after closing.")
    }
}
