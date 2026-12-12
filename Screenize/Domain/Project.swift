import Foundation

struct StudioError: LocalizedError {
    let code: String
    let message: String

    init(_ message: String, code: String = "invalid_request") {
        self.message = message
        self.code = code
    }

    var errorDescription: String? { message }

    static let conflict = Self("The project changed. Reload it before editing.", code: "revision_conflict")
    static let noTake = Self("Record or import a take first.", code: "no_take")
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw StudioError(message) }
}

extension Double {
    func bounded(_ low: Double, _ high: Double) -> Double { min(high, max(low, self)) }
}

/// Source-relative coordinates, with the origin at the lower left.
struct NormalizedPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double

    static let middle = Self(x: 0.5, y: 0.5)
    var valid: Bool { (0...1).contains(x) && (0...1).contains(y) }

    func mixed(with other: Self, fraction: Double) -> Self {
        Self(x: x + (other.x - x) * fraction, y: y + (other.y - y) * fraction)
    }
}

enum CaptureMode: String, Codable, CaseIterable {
    case direct, rehearsal, replay, imported
}

struct Clip: Codable, Equatable {
    var start: Double
    var end: Double
    var rate: Double = 1
    var duration: Double { (end - start) / rate }
}

enum Backdrop: String, Codable, CaseIterable {
    case indigo, dusk, lagoon, charcoal, paper
}

struct Style: Codable, Equatable {
    var backdrop: Backdrop = .indigo
    var inset: Double = 0.055
    var corners: Double = 0.024
    var clicks = true
    var muted = false

    func validate() throws {
        try require((0...0.25).contains(inset) && (0...0.2).contains(corners), "Invalid inset or corner radius.")
    }
}

struct Focus: Codable, Equatable {
    var start: Double
    var end: Double
    var center: NormalizedPoint
    var zoom: Double
}

struct CameraSettings: Codable, Equatable {
    var automatic = true
    var strength = 1.85
    var hold = 1.65
    var manual: [Focus] = []

    func validate(duration: Double) throws {
        try require((1...4).contains(strength) && (0.4...6).contains(hold), "Invalid zoom strength or hold.")
        var previous = 0.0
        for region in manual {
            try require(region.start >= previous && region.end <= duration + 0.00001 &&
                        region.end > region.start && region.center.valid && (1...5).contains(region.zoom),
                        "Manual regions must be ordered, disjoint and inside the edited timeline.")
            previous = region.end
        }
    }
}

struct Edit: Codable, Equatable {
    var clips: [Clip]
    var camera = CameraSettings()
    var style = Style()
    var duration: Double { clips.reduce(0) { $0 + $1.duration } }

    func validate(mediaDuration: Double) throws {
        try require(!clips.isEmpty && clips.count <= 1000, "An edit needs 1 to 1,000 clips.")
        for clip in clips {
            try require(clip.start >= 0 && clip.end <= mediaDuration + 0.00001 &&
                        clip.end - clip.start >= 0.01 && (0.25...4).contains(clip.rate),
                        "Clips require positive source ranges and playback rates between 0.25 and 4.")
        }
        try style.validate()
        try camera.validate(duration: duration)
    }

    /// Map source cues through cuts, repeats and speed changes, without mutating the recording.
    func timeline(_ events: [Step]) -> [Step] {
        var offset = 0.0
        var output: [Step] = []
        for clip in clips {
            defer { offset += clip.duration }
            let first = events.lastIndexBefore(clip.start.nextDown, by: \.at) + 1
            let last = events.lastIndexBefore(clip.end.nextDown, by: \.at) + 1
            for var event in events[first..<last] {
                event.duration = min(event.length, clip.end - event.at) / clip.rate
                event.at = offset + (event.at - clip.start) / clip.rate
                output.append(event)
            }
        }
        return output
    }

    func split(at time: Double) throws -> [Clip] {
        var elapsed = 0.0
        for (index, clip) in clips.enumerated() {
            defer { elapsed += clip.duration }
            let source = clip.start + (time - elapsed) * clip.rate
            if source - clip.start >= 0.01 && clip.end - source >= 0.01 {
                var result = clips
                result[index].end = source
                result.insert(Clip(start: source, end: clip.end, rate: clip.rate), at: index + 1)
                return result
            }
        }
        throw StudioError("Move the playhead inside a clip to split it.")
    }
}

struct Take: Codable, Equatable, Identifiable {
    let id: UUID
    let mode: CaptureMode
    let source: String
    let mediaPath: String
    let duration: Double
    let events: [Step]
    var edit: Edit
}

struct Project: Codable, Equatable {
    static let format = 6
    var version = Self.format
    var id = UUID()
    var revision = 0
    var name: String
    var scenario: [Step] = []
    var takes: [Take] = []
    var activeID: UUID?

    var active: Take? { takes.first { $0.id == activeID } }

    func validate() throws {
        try require(version == Self.format, "Unsupported project version.")
        try require(!name.isEmpty && revision >= 0 && revision < Int.max, "Invalid project header.")
        try require(Set(takes.map(\.id)).count == takes.count, "Duplicate take ID.")
        try require(takes.isEmpty ? activeID == nil : active != nil, "Unknown active take.")
        try Scenario.validate(scenario)
        for take in takes {
            try require((0.01...86_400).contains(take.duration), "Source duration must be between 0.01 seconds and 24 hours.")
            let file = URL(fileURLWithPath: take.mediaPath)
            try require(["mov", "mp4", "m4v"].contains(file.pathExtension) &&
                        take.mediaPath == "recording/\(take.id.uuidString).\(file.pathExtension)", "Invalid recording path.")
            try Scenario.validate(take.events)
            try take.edit.validate(mediaDuration: take.duration)
        }
    }

    mutating func apply(_ change: Change) throws {
        var candidate = self
        if let name = change.name { candidate.name = name }
        if let scenario = change.scenario { candidate.scenario = scenario }
        if let takeID = change.takeID { candidate.activeID = takeID }
        if let edit = change.edit {
            guard let index = candidate.takes.firstIndex(where: { $0.id == candidate.activeID }) else {
                throw StudioError.noTake
            }
            candidate.takes[index].edit = edit
        }
        try candidate.validate()
        self = candidate
    }

    mutating func append(_ take: Take) {
        if take.mode == .rehearsal { scenario = take.events }
        takes.append(take)
        activeID = take.id
    }
}

/// The same atomic mutation is accepted by the editor and the agent protocol.
struct Change: Codable {
    var name: String?
    var scenario: [Step]?
    var takeID: UUID?
    var edit: Edit?
}
