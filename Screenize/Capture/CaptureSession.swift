import AppKit
import AVFoundation
import Foundation
import ScreenCaptureKit

@MainActor
final class CaptureSession {
    let store: ProjectStore
    let snapshot: Project
    let options: CaptureOptions
    let source: CaptureSource
    let temporary: URL
    private let writer: StreamWriter
    private let stream: SCStream
    private let monitor: InteractionMonitor
    private let replay: Replay?
    private var replayed: [Step] = []
    private(set) var paused = false
    private var closed = false

    var elapsed: Double { writer.elapsed }
    var error: Error? { writer.error }

    private init(store: ProjectStore, snapshot: Project, options: CaptureOptions,
                 source: CaptureSource, filter: SCContentFilter) throws {
        self.store = store
        self.snapshot = snapshot
        self.options = options
        self.source = source
        let mic = options.microphone == true
        if options.mode == .replay {
            replay = try Replay(source: source, expectedBundle: options.expectedBundle, steps: snapshot.scenario)
        } else {
            replay = nil
        }
        let config = SCStreamConfiguration()
        let nativeScale: Double
        if #available(macOS 14, *) {
            nativeScale = max(1, Double(filter.pointPixelScale))
        } else {
            nativeScale = NSScreen.screens.first { screen in
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                return id.map { CGDisplayBounds($0).contains(CGPoint(x: source.frame.midX, y: source.frame.midY)) } ?? false
            }.map { Double($0.backingScaleFactor) } ?? 1
        }
        let scale = min(nativeScale, 4096 / source.frame.width, 2304 / source.frame.height)
        config.width = max(2, Int(source.frame.width * scale / 2) * 2)
        config.height = max(2, Int(source.frame.height * scale / 2) * 2)
        config.queueDepth = 5
        config.showsCursor = options.mode != .replay
        config.minimumFrameInterval = CMTime(value: 1, timescale: options.fps == 60 ? 60 : 30)
        config.capturesAudio = options.systemAudio == true
        config.excludesCurrentProcessAudio = true
        if #available(macOS 14, *) { config.ignoreShadowsSingleWindow = true }
        if #available(macOS 15, *) { config.captureMicrophone = mic }
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Screenize-\(UUID().uuidString).mov")
        writer = try StreamWriter(url: temporary, config: config, mic: mic)
        monitor = InteractionMonitor(source: source, writer: writer, mode: options.mode)
        stream = SCStream(filter: filter, configuration: config, delegate: writer)
        try stream.addStreamOutput(writer, type: .screen, sampleHandlerQueue: writer.queue)
        if config.capturesAudio { try stream.addStreamOutput(writer, type: .audio, sampleHandlerQueue: writer.queue) }
        if #available(macOS 15, *), mic {
            try stream.addStreamOutput(writer, type: .microphone, sampleHandlerQueue: writer.queue)
        }
    }

    static func begin(store: ProjectStore, revision: Int, options: CaptureOptions) async throws -> CaptureSession {
        let snapshot = try store.load()
        guard snapshot.revision == revision else { throw StudioError.conflict }
        try require(options.mode != .imported && [30, 60].contains(options.fps ?? 30), "Choose a capture mode and 30 or 60 fps.")
        let catalog = try await SourceCatalog.fetch()
        guard let source = catalog.sources.first(where: { $0.id == options.sourceID }),
              let filter = catalog.filters[options.sourceID] else {
            throw StudioError("Capture source is no longer available.", code: "missing_source")
        }
        if options.mode == .rehearsal {
            try require(source.window != nil, "Rehearse a single window so the actions can be targeted during replay.")
        }
        if options.microphone == true {
            guard #available(macOS 15, *) else { throw StudioError("Microphone capture requires macOS 15 or later.") }
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw StudioError("Microphone access was denied.") }
        }
        let session = try Self(store: store, snapshot: snapshot, options: options, source: source, filter: filter)
        do {
            try await session.stream.startCapture()
            for _ in 0..<150 {
                if let error = session.writer.error { throw error }
                if session.writer.ready {
                    if options.mode != .replay { session.monitor.start() }
                    return session
                }
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            throw StudioError("Timed out waiting for the first screen frame.")
        } catch {
            await session.cancel()
            throw error
        }
    }

    func runReplay() async throws {
        guard let replay, !closed else { throw StudioError("No active replay.") }
        replayed = try await replay.run(snapshot.scenario, clock: writer)
    }

    func pause(_ enabled: Bool) throws {
        try require(!closed && replay == nil, "Cannot pause replay.")
        writer.pause(enabled)
        monitor.pause(enabled)
        paused = enabled
    }

    func cancel() async {
        guard !closed else { return }
        closed = true
        _ = monitor.stop()
        try? await stream.stopCapture()
        writer.cancel()
        try? FileManager.default.removeItem(at: temporary)
    }

    func finish() async throws -> Project {
        try require(!closed, "This capture is already closed.")
        closed = true
        let stopped = StreamWriter.now
        let events = replay == nil ? monitor.stop() : replayed
        do {
            try await stream.stopCapture()
            try await writer.finish(at: stopped)
        } catch {
            writer.cancel()
            throw error
        }
        do {
            let duration = try await Movie.inspect(temporary)
            var initial = Edit(clips: [Clip(start: 0, end: duration)])
            if let prior = snapshot.active?.edit {
                initial.style = prior.style
                initial.camera = prior.camera
                initial.camera.manual = []
            }
            let project = try store.add(media: temporary, duration: duration, events: events.filter { $0.at < duration },
                                        mode: options.mode, source: source.name, revision: snapshot.revision, initial: initial)
            try? FileManager.default.removeItem(at: temporary)
            return project
        } catch {
            throw StudioError("\(error.localizedDescription) Recover the recording at \(temporary.path)", code: "unpublished_take")
        }
    }
}
