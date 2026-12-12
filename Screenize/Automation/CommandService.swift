import Foundation

@MainActor
final class CommandService {
    private var capture: CaptureSession?

    func run(_ name: String, _ args: Object, persistent: Bool = true) async throws -> Any {
        guard let tool = Tool(rawValue: name) else { throw StudioError("Unknown tool \(name).", code: "unknown_tool") }
        try tool.validate(args)
        switch tool {
        case .sourcesList:
            return try await Wire.object(SourceCatalog.fetch().sources)
        case .captureStatus: return status()
        case .captureCancel, .capturePause, .captureStop:
            guard let capture else { throw StudioError("No active capture.", code: "not_recording") }
            if tool == .capturePause {
                try capture.pause(args["paused"] as? Bool == true)
                return status()
            }
            self.capture = nil
            if tool == .captureCancel {
                await capture.cancel()
                return status()
            }
            return try await Wire.object(capture.finish())
        default: break
        }
        let store = try ProjectStore(path("project", args))
        let revision = args["revision"] as? Int ?? -1
        switch tool {
        case .projectCreate:
            let name = args["name"] as? String ?? store.url.deletingPathExtension().lastPathComponent
            let steps = try Wire.decode([Step].self, args["scenario"] ?? [])
            return try Wire.object(store.create(name: name, scenario: steps))
        case .projectRead: return try Wire.object(store.load())
        case .projectEdit:
            return try Wire.object(apply(args["change"] as? Object ?? [:], to: store, revision: revision))
        case .movieImport:
            let steps = try Wire.decode([Step].self, args["events"] ?? [])
            return try await Wire.object(store.importMovie(path("input", args), revision: revision, events: steps))
        case .legacyImport:
            return try await Wire.object(store.importLegacy(path("input", args), revision: revision))
        case .scenarioCheck:
            let project = try store.load()
            try Scenario.validate(project.scenario, forReplay: true)
            return ["steps": project.scenario.count, "duration": Scenario.duration(project.scenario), "revision": project.revision]
        case .captureRecord, .captureStart, .scenarioReplay:
            try require(tool != .captureStart || persistent, "Use --agent or --mcp for capture_start, or use capture_record.")
            return try await record(tool, args: args, store: store, revision: revision)
        case .cameraPlan, .renderExport, .renderFrame:
            guard let take = try store.load().active else { throw StudioError.noTake }
            if tool == .cameraPlan {
                let plan = CameraPlan(take: take)
                let times = args["times"] as? [Double] ?? []
                try require(times.allSatisfy { $0 >= 0 && $0 <= take.edit.duration }, "Time outside the edit.")
                let frames = times.map { CameraKey(time: $0, crop: plan.sample(at: $0)) }
                return ["plan": try Wire.object(plan), "samples": try Wire.object(frames)]
            }
            let output = try path("output", args)
            let movie = try await Movie(store: store, take: take)
            if tool == .renderFrame {
                try await movie.frame(at: args["time"] as? Double ?? 0, to: output)
            } else {
                try await movie.export(to: output)
            }
            return ["output": output.path, "duration": movie.duration]
        default: throw StudioError("Unsupported operation.")
        }
    }

    private func path(_ field: String, _ args: Object) throws -> URL {
        guard let value = args[field] as? String, value.hasPrefix("/"), !value.contains("\0") else {
            throw StudioError("\(field) must be an absolute file path.")
        }
        return URL(fileURLWithPath: value).standardizedFileURL
    }

    private func apply(_ patch: Object, to store: ProjectStore, revision: Int) throws -> Project {
        try require(!patch.isEmpty, "Empty change.")
        var update = patch
        if let edit = patch["edit"] as? Object {
            let project = try store.load()
            guard project.revision == revision else { throw StudioError.conflict }
            let target = (patch["takeID"] as? String).flatMap(UUID.init(uuidString:)) ?? project.activeID
            guard let take = project.takes.first(where: { $0.id == target }),
                  let current = try Wire.object(take.edit) as? Object else { throw StudioError.noTake }
            update["edit"] = Wire.merge(edit, into: current)
        }
        return try store.commit(Wire.decode(Change.self, update), revision: revision)
    }

    private func status() -> Object {
        guard let capture else { return ["state": "idle"] }
        var info: Object = ["state": capture.paused ? "paused" : "recording", "seconds": capture.elapsed,
                            "mode": capture.options.mode.rawValue, "sourceID": capture.source.id]
        if let error = capture.error { info["error"] = error.localizedDescription }
        return info
    }

    private func record(_ tool: Tool, args: Object, store: ProjectStore, revision: Int) async throws -> Any {
        try require(capture == nil, "A recording is already running.")
        var fields = args
        if tool == .scenarioReplay { fields["mode"] = CaptureMode.replay.rawValue }
        let options = try Wire.decode(CaptureOptions.self, fields)
        let session = try await CaptureSession.begin(store: store, revision: revision, options: options)
        capture = session
        if tool == .captureStart { return status() }
        defer { capture = nil }
        do {
            if tool == .scenarioReplay {
                try await session.runReplay()
            } else {
                let seconds = args["seconds"] as? Double ?? 0
                try require((0.1...3600).contains(seconds), "Invalid capture duration.")
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            return try await Wire.object(session.finish())
        } catch {
            await session.cancel()
            throw error
        }
    }

    func shutdown() async {
        await capture?.cancel()
        capture = nil
    }
}
