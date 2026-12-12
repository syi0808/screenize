import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

enum Inspector: String, CaseIterable {
    case edit = "Edit"
    case camera = "Camera"
    case script = "Script"
}

@MainActor
final class StudioModel: ObservableObject {
    @Published private(set) var project: Project?
    @Published var errorMessage: String?
    @Published var position = 0.0
    @Published var playing = false
    @Published var inspector: Inspector = .edit
    @Published var selectedClip = 0
    @Published var setup: CaptureMode?
    @Published var progress: String?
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
                if time.seconds >= self.duration - 0.015 { self.playing = false }
            }
        }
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
        progress = "Importing movie…"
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
        halt()
        if resetTime || current?.id != value.activeID {
            position = 0
            selectedClip = 0
        }
        previewTask?.cancel()
        previewError = nil
        statusObserver = nil
        player.replaceCurrentItem(with: nil)
        guard let store, let take = value.active else { return }
        selectedClip = min(selectedClip, take.edit.clips.count - 1)
        plan = CameraPlan(take: take)
        position = min(position, duration)
        previewTask = Task {
            do {
                let movie = try await Movie(store: store, take: take)
                try Task.checkCancellation()
                outputSize = movie.filters.renderSize
                let item = movie.playerItem()
                statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    if item.status == .failed {
                        let message = item.error?.localizedDescription ?? "Cannot play this recording."
                        Task { @MainActor in self?.previewError = message }
                    }
                }
                player.replaceCurrentItem(with: item)
                seek(position)
            } catch {
                if !Task.isCancelled { report(error) }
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

    func apply(_ change: Change) {
        guard let inverse = perform(change) else { return }
        previous.append(inverse)
        if previous.count > 100 { previous.removeFirst() }
        next.removeAll()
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

    func edit(_ update: (inout Edit) throws -> Void) {
        guard var edit = take?.edit else { return }
        do {
            try update(&edit)
            guard edit != take?.edit else { return }
            apply(Change(edit: edit))
        } catch { report(error) }
    }

    func seek(_ time: Double) {
        position = time.bounded(0, duration)
        player.seek(to: .studio(position), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func toggle() {
        guard canEdit else { return }
        if playing { halt() } else {
            if position >= duration - 0.02 { seek(0) }
            player.play()
            playing = true
        }
    }

    func halt() {
        player.pause()
        playing = false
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
        progress = "Starting capture…"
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
        progress = "Saving take…"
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
            progress = "Saving take…"
            reset(try await session.finish())
            if session.options.mode == .rehearsal { inspector = .script }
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
        progress = "Exporting movie…"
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

extension CaptureMode: Identifiable {
    var id: String { rawValue }
}

extension Double {
    var timecode: String {
        let ticks = Int((max(0, isFinite ? self : 0) * 100).rounded())
        return String(format: "%02d:%02d.%02d", ticks / 6000, ticks / 100 % 60, ticks % 100)
    }
}
