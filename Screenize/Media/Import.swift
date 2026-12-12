import Foundation

extension ProjectStore {
    func importMovie(_ input: URL, revision: Int, events: [Step] = []) async throws -> Project {
        let duration = try await Movie.inspect(input)
        try require(events.allSatisfy { $0.at < duration }, "Interaction starts outside the movie.")
        return try add(media: input, duration: duration, events: events, mode: .imported,
                       source: input.lastPathComponent, revision: revision)
    }

    /// Older packages stay read-only. Rebuild suggestions from the original click stream.
    func importLegacy(_ input: URL, revision: Int) async throws -> Project {
        let legacy = ProjectStore(input)
        let info = try legacy.read(LegacyManifest.self, at: "project.json")
        try require([4, 5].contains(info.version), "Only v4 and v5 legacy projects can be imported.")
        let source = try legacy.checkedFile(info.media.videoPath)
        let duration = try await Movie.inspect(source)
        var events: [Step] = []
        if let interop = info.interop, let path = interop.streams.mouseClicks,
           let meta = try? legacy.read(LegacyMetadata.self, at: interop.recordingMetadataPath),
           let clicks = try? legacy.read([LegacyClick].self, at: path) {
            events = clicks.compactMap { click -> Step? in
                let time = (click.processTimeMs - meta.processTimeStartMs) / 1000
                let point = NormalizedPoint(x: click.x / meta.display.widthPx, y: 1 - click.y / meta.display.heightPx)
                guard click.type == "mouseDown" && time >= 0 && time < duration && point.valid else { return nil }
                return Step(at: time, kind: click.button == "right" ? .rightClick : .click, point: point)
            }.sorted { $0.at < $1.at }
        }
        let start = max(0, info.timeline?.trimStart ?? 0)
        let end = min(duration, info.timeline?.trimEnd ?? duration)
        let edit = Edit(clips: [Clip(start: start, end: end)])
        return try add(media: source, duration: duration, events: events, mode: .imported,
                       source: input.lastPathComponent, revision: revision, initial: edit)
    }

    private func read<T: Decodable>(_ type: T.Type, at path: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: checkedFile(path)))
    }
}

private struct LegacyManifest: Decodable {
    struct Media: Decodable { let videoPath: String }
    struct Timeline: Decodable { let trimStart: Double?; let trimEnd: Double? }
    struct Streams: Decodable { let mouseClicks: String? }
    struct Interop: Decodable { let recordingMetadataPath: String; let streams: Streams }
    let version: Int
    let media: Media
    let timeline: Timeline?
    let interop: Interop?
}

private struct LegacyMetadata: Decodable {
    struct Display: Decodable { let widthPx: Double; let heightPx: Double }
    let processTimeStartMs: Double
    let display: Display
}

private struct LegacyClick: Decodable {
    let type: String
    let button: String?
    let processTimeMs: Double
    let x: Double
    let y: Double
}
