import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

enum Inspector: String, CaseIterable {
    case edit = "Edit"
    case camera = "Camera"
    case script = "Script"
}

/// Frequent clock ticks should invalidate only the transport and the playhead.
@MainActor
final class Playhead: ObservableObject {
    @Published var time = 0.0
}

@MainActor
final class StudioModel: ObservableObject {
    @Published private(set) var project: Project?
    @Published var errorMessage: String?
    let playhead = Playhead()
    weak var surface: AVPlayerView?
    var position: Double {
        get { playhead.time }
        set { playhead.time = newValue }
    }
    @Published var playing = false
    @Published var inspector: Inspector = .edit
    @Published var selectedClip = 0
    @Published var setup: CaptureMode?
    @Published var progress: StudioOperation?
    @Published private(set) var poster: CGImage?
    private var posterTask: Task<Void, Never>?
    @Published private var movie: Movie?
    weak var workspace: WorkspaceController?
    @Published var isRecording = false
    @Published var isReplaying = false
    @Published var paused = false
    @Published var timer = 0.0
    @Published var plan = CameraPlan(events: [], duration: 0, settings: CameraSettings())
    @Published var exported: URL?
    @Published var previewError: String?
    @Published var outputSize = CGSize(width: 16, height: 9)

    let player = AVPlayer()
    private var store: ProjectStore?
    private var previous: [Change] = []
    private var next: [Change] = []
    private var capture: CaptureSession?
    private var replayTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var observer: Any?
    private var statusObserver: NSKeyValueObservation?
    private var monitor: Task<Void, Never>?

    var busy: Bool { isRecording || progress != nil }
    var canEdit: Bool { !busy && take != nil }
    var canPlay: Bool { canEdit && movie != nil && previewError == nil }
    var canUndo: Bool { !busy && !previous.isEmpty }
    var canRedo: Bool { !busy && !next.isEmpty }
    var take: Take? { project?.active }
    var duration: Double { take?.edit.duration ?? 0 }
    var steps: [Step] { project?.scenario ?? [] }

    init() {
        observer = player.addPeriodicTimeObserver(forInterval: .studio(1 / 30), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, time.seconds.isFinite, self.playing else { return }
                self.position = time.seconds
                if time.seconds >= self.duration - 0.015 { self.halt() }
            }
        }
    }

    func closeProject() {
        guard !busy else { return }
        clearPreview()
        workspace?.view.window?.representedURL = nil
        store = nil
        project = nil
        exported = nil
        previous.removeAll()
        next.removeAll()
        position = 0
        selectedClip = 0
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
    }

    func create() {
        guard !busy else { return }
        let panel = NSSavePanel()
        panel.title = "New Screenize project"
        panel.nameFieldStringValue = "Untitled.screenize"
        panel.allowedContentTypes = [UTType(filenameExtension: "screenize") ?? .package]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let location = ProjectStore(url)
            let new = try location.create(name: url.deletingPathExtension().lastPathComponent)
            store = location
            reset(new)
        } catch { report(error) }
    }

    func openPanel() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "screenize") ?? .package]
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard !busy else { return }
        let location = ProjectStore(url)
        do {
            let opened = try location.load()
            store = location
            reset(opened)
        } catch let error as StudioError where error.code == "incompatible_version" {
            let dialog = NSAlert()
            dialog.messageText = "Import a copy of this project?"
            dialog.informativeText = "Copy v4/v5 video, trim and clicks. Other effects and separate audio stay in the original."
            dialog.addButton(withTitle: "Choose Destination…")
            dialog.addButton(withTitle: "Cancel")
            guard dialog.runModal() == .alertFirstButtonReturn else { return }
            let old = project?.id
            create()
            if project?.id != old { add(url, legacy: true) }
        } catch { report(error) }
    }

    func reload() {
        guard !busy, let store else { return }
        do {
            let latest = try store.load()
            if latest.revision != project?.revision || latest.id != project?.id { reset(latest) }
        } catch { report(error) }
    }

    func importPanel() {
        guard !busy else { return }
        if project == nil { create() }
        guard project != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, UTType(filenameExtension: "m4v") ?? .mpeg4Movie]
        guard panel.runModal() == .OK, let input = panel.url else { return }
        add(input, legacy: false)
    }

    private func add(_ url: URL, legacy: Bool) {
        guard let store, let project else { return }
        progress = .importing
        Task {
            defer { progress = nil }
            do {
                let updated = try await (legacy ? store.importLegacy(url, revision: project.revision)
                                          : store.importMovie(url, revision: project.revision))
                reset(updated)
            } catch { report(error) }
        }
    }

    private func reset(_ value: Project) {
        if let projectURL, project?.id != value.id, NSApp.activationPolicy() != .prohibited {
            NSDocumentController.shared.noteNewRecentDocumentURL(projectURL)
        }
        previous.removeAll()
        next.removeAll()
        exported = nil
        inspector = value.active == nil && !value.scenario.isEmpty ? .script : .edit
        display(value, resetTime: true)
    }

    private func display(_ value: Project, resetTime: Bool = false) {
        let current = take
        project = value
        guard resetTime || current != value.active else { return }
        let replacingTake = resetTime || current?.id != value.activeID
        clearPreview(detach: replacingTake)
        if replacingTake {
            position = 0
            selectedClip = 0
        }
        guard let store, let take = value.active else { return }
        selectedClip = min(selectedClip, take.edit.clips.count - 1)
        plan = CameraPlan(take: take)
        position = min(position, duration)
        previewTask = Task {
            do {
                // Coalesce rapid edits and history navigation before replacing the player timebase.
                if !replacingTake { try await Task.sleep(nanoseconds: 90_000_000) }
                try Task.checkCancellation()
                let movie = try await Movie(store: store, take: take)
                try Task.checkCancellation()
                self.movie = movie
                outputSize = movie.filters.renderSize
                seek(position)
            } catch {
                if !Task.isCancelled {
                    clearPreview()
                    report(error)
                }
            }
        }
    }

    // Keep AVPlayer idle while opening a take or changing edits. A timebase and audio
    // session are only needed once the user starts playback or scrubs the filmstrip.
    func preparePlayback() {
        guard let movie, player.currentItem == nil else { return }
        let item = movie.playerItem()
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .failed {
                let message = item.error?.localizedDescription ?? "Cannot play this recording."
                Task { @MainActor in
                    guard let self, self.player.currentItem === item else { return }
                    self.previewError = message
                    self.halt()
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.seek(to: .studio(position), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func clearPreview(detach: Bool = true) {
        if playing {
            player.pause()
            playing = false
        }
        previewTask?.cancel()
        posterTask?.cancel()
        movie = nil
        previewError = nil
        statusObserver = nil
        if player.currentItem != nil {
            player.currentItem?.cancelPendingSeeks()
            player.replaceCurrentItem(with: nil)
        }
        if detach {
            poster = nil
            plan = CameraPlan(events: [], duration: 0, settings: CameraSettings())
        }
    }

    // A still also makes scrubbing usable on machines without a working playback decoder.
    private func updatePoster() {
        posterTask?.cancel()
        guard let movie, !playing else { return }
        let time = min(position, max(0, duration - 1 / 30))
        posterTask = Task {
            do {
                try await Task.sleep(nanoseconds: player.currentItem == nil ? 40_000_000 : 160_000_000)
                guard player.currentItem == nil || surface?.isReadyForDisplay != true ||
                        previewError != nil || position >= duration else { return }
                let still = try await movie.still(at: time, maximumSize: CGSize(width: 2560, height: 1600))
                try Task.checkCancellation()
                poster = still
            } catch {
                if !Task.isCancelled && player.currentItem == nil { preparePlayback() }
            }
        }
    }

    private func perform(_ change: Change) -> Change? {
        guard let store, let project, !busy else { return nil }
        do {
            let inverse = Change(name: change.name == nil ? nil : project.name,
                                 scenario: change.scenario == nil ? nil : project.scenario,
                                 takeID: change.takeID == nil ? nil : project.activeID,
                                 edit: change.edit == nil ? nil : project.active?.edit)
            let updated = try store.commit(change, revision: project.revision)
            display(updated)
            return inverse
        } catch {
            report(error)
            return nil
        }
    }

    @discardableResult
    func apply(_ change: Change) -> Bool {
        guard let inverse = perform(change) else { return false }
        previous.append(inverse)
        if previous.count > 100 { previous.removeFirst() }
        next.removeAll()
        return true
    }

    func undo() {
        if let change = previous.last, let inverse = perform(change) {
            previous.removeLast()
            next.append(inverse)
        }
    }

    func redo() {
        if let change = next.last, let inverse = perform(change) {
            next.removeLast()
            previous.append(inverse)
        }
    }

    @discardableResult
    func edit(_ update: (inout Edit) throws -> Void) -> Bool {
        guard var edit = take?.edit else { return false }
        do {
            try update(&edit)
            guard edit != take?.edit else { return true }
            return apply(Change(edit: edit))
        } catch {
            report(error)
            return false
        }
    }

    func seek(_ time: Double) {
        position = time.bounded(0, duration)
        guard movie != nil else { return }
        if player.currentItem != nil {
            if poster != nil { poster = nil }
            player.seek(to: .studio(position), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        updatePoster()
    }

    func toggle() {
        guard canPlay else { return }
        if playing { halt() } else {
            if position >= duration - 0.02 { seek(0) }
            posterTask?.cancel()
            poster = nil
            preparePlayback()
            player.play()
            playing = true
        }
    }

    func halt() {
        player.pause()
        playing = false
        updatePoster()
    }

    func configure(_ mode: CaptureMode) {
        guard !busy else { return }
        if project == nil { create() }
        guard project != nil else { return }
        halt()
        setup = mode
    }

    func begin(_ options: CaptureOptions) {
        guard let store, let project, !busy else { return }
        setup = nil
        progress = .starting
        Task {
            do {
                let session = try await CaptureSession.begin(store: store, revision: project.revision, options: options)
                capture = session
                progress = nil
                isRecording = true
                paused = false
                timer = 0
                isReplaying = options.mode == .replay
                monitor = Task {
                    while !Task.isCancelled && isRecording {
                        timer = session.elapsed
                        if session.error != nil { stop(); break }
                        try? await Task.sleep(nanoseconds: 150_000_000)
                    }
                }
                if isReplaying { replayTask = Task { await finish(session, replay: true) } }
            } catch { progress = nil; report(error) }
        }
    }

    func pause() {
        guard let capture else { return }
        do {
            try capture.pause(!paused)
            paused.toggle()
        } catch { report(error) }
    }

    func stop() {
        guard let capture, progress == nil else { return }
        if isReplaying { replayTask?.cancel(); return }
        progress = .saving
        Task { await finish(capture, replay: false) }
    }

    private func finish(_ session: CaptureSession, replay: Bool) async {
        defer {
            monitor?.cancel()
            capture = nil
            progress = nil
            isRecording = false
            isReplaying = false
            bringForward()
        }
        do {
            if replay { try await session.runReplay() }
            progress = .saving
            reset(try await session.finish())
            if session.options.mode == .rehearsal { show(.script) }
        } catch {
            await session.cancel()
            report(error)
        }
    }

    func export() {
        guard canEdit, let store, let take else { return }
        halt()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.nameFieldStringValue = (project?.name ?? "Video") + ".mp4"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        progress = .exporting
        exportTask = Task {
            defer { progress = nil; exportTask = nil }
            do {
                let movie = try await Movie(store: store, take: take)
                try await movie.export(to: output)
                exported = output
            } catch { report(error) }
        }
    }

    func cancelExport() { exportTask?.cancel() }

    private func report(_ error: Error) {
        if !(error is CancellationError) { errorMessage = error.localizedDescription }
    }
}

extension StudioModel {
    var projectURL: URL? { store?.url }
    var captureTitle: String { paused ? "Paused" : (isReplaying ? "Replaying" : "Recording") }
    var takeDescription: String {
        guard let take, let index = project?.takes.firstIndex(where: { $0.id == take.id }) else { return "No takes" }
        return "Take \(index + 1) · \(take.mode.rawValue.capitalized) · \(duration.shortTime)"
    }

    func split() {
        let time = position
        if edit({ $0.clips = try $0.split(at: time) }), let clips = take?.edit.clips {
            selectedClip = ClipPosition.resolve(time, in: clips)?.index ?? selectedClip
        }
    }

    func receive(_ url: URL) -> Bool {
        guard !busy else { return false }
        switch url.pathExtension.lowercased() {
        case "screenize": open(url)
        case "mov", "mp4", "m4v":
            if project == nil { create() }
            guard project != nil else { return false }
            add(url, legacy: false)
        default: return false
        }
        return true
    }

    func toggleSidebar() { workspace?.toggleSidebar(nil) }
    func toggleInspector() { workspace?.setInspectorHidden() }

    func show(_ pane: Inspector) {
        inspector = pane
        workspace?.setInspectorHidden(false)
    }

    func mediaURL(_ take: Take) -> URL? { try? store?.checkedFile(take.mediaPath) }

    func reveal(_ take: Take) {
        if let url = mediaURL(take) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func revealProject() {
        if let projectURL { NSWorkspace.shared.activateFileViewerSelecting([projectURL]) }
    }
}

extension CaptureMode: Identifiable {
    var id: String { rawValue }
}

extension Double {
    var shortTime: String {
        let seconds = Int(max(0, isFinite ? self : 0))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    var timecode: String {
        let ticks = Int((max(0, isFinite ? self : 0) * 100).rounded())
        return String(format: "%02d:%02d.%02d", ticks / 6000, ticks / 100 % 60, ticks % 100)
    }
}
