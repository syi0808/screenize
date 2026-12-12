import Foundation

struct ControlArea: Codable, Equatable, Sendable {
    var low: NormalizedPoint
    var high: NormalizedPoint
    var valid: Bool { low.valid && high.valid && low.x < high.x && low.y < high.y }

    func contains(_ point: NormalizedPoint) -> Bool {
        point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y
    }
}

struct Step: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case click, doubleClick, rightClick, move, drag, scroll, text, key, wait, focus

        var usesPoint: Bool { self != .wait && self != .key && self != .text }
        var isClick: Bool { self == .click || self == .doubleClick || self == .rightClick }
    }

    var at: Double
    var kind: Kind
    var duration: Double?
    var point: NormalizedPoint?
    var to: NormalizedPoint?
    var delta: Int?
    var text: String?
    var key: String?
    var label: String?
    var area: ControlArea?

    var length: Double { duration ?? 0 }
    var end: Double { at + length }
    var needsText: Bool { kind == .text && (text ?? "").isEmpty }

    static func draft(_ kind: Kind, at time: Double) -> Self {
        var step = Self(at: time, kind: kind, duration: 0.35)
        if kind.usesPoint { step.point = .middle }
        if kind == .drag { step.to = NormalizedPoint(x: 0.7, y: 0.5) }
        if kind == .scroll { step.delta = -240 }
        if kind == .key { step.key = "return" }
        return step
    }
}

enum Scenario {
    static let keyCodes: [String: UInt16] = [
        "return": 36, "tab": 48, "delete": 51, "space": 49,
        "left": 123, "right": 124, "down": 125, "up": 126
    ]

    static func validate(_ steps: [Step], forReplay: Bool = false) throws {
        try require(steps.count <= 100_000, "Too many steps.")
        if forReplay { try require(!steps.isEmpty, "The scenario is empty.") }
        var last = 0.0
        var busyUntil = 0.0
        for (index, step) in steps.enumerated() {
            let prefix = "Step \(index + 1)"
            try require(step.at >= last && step.end <= 86_400 && step.length >= 0, "\(prefix) has invalid timing.")
            try require(step.point?.valid != false && step.to?.valid != false, "\(prefix) lies outside the source.")
            try require(!step.kind.usesPoint || step.point != nil, "\(prefix) needs a point.")
            if let area = step.area {
                try require(area.valid && step.point.map(area.contains) == true, "\(prefix) has invalid control bounds.")
            }
            if step.kind == .drag { try require(step.to != nil, "\(prefix) needs a drag destination.") }
            if step.kind == .scroll {
                try require((-100_000...100_000).contains(step.delta ?? 0) && (step.delta ?? 0) != 0, "\(prefix) needs a scroll delta.")
            }
            if step.kind == .key { try require(keyCodes[step.key ?? ""] != nil, "\(prefix) has an unsupported key.") }
            if step.kind == .text {
                if forReplay { try require(!step.needsText, "\(prefix) needs replacement text before replay.") }
                try require((step.text?.utf16.count ?? 0) <= 4096, "\(prefix) is too long.")
            }
            if forReplay && step.kind != .focus {
                try require(step.at + 0.0001 >= busyUntil, "\(prefix) overlaps a previous action.")
                busyUntil = step.end
            }
            last = step.at
        }
    }

    static func duration(_ steps: [Step]) -> Double {
        steps.map(\.end).max() ?? 0
    }

    /// Moving a step carries its trailing pause, preserving the other beats.
    static func move(_ steps: [Step], from: Int, to: Int) -> [Step] {
        guard steps.indices.contains(from), steps.indices.contains(to), let first = steps.first else { return steps }
        var slots = steps.enumerated().map { index, step in
            let next = index + 1 < steps.count ? steps[index + 1].at : step.end
            return (step, max(step.length, next - step.at))
        }
        slots.insert(slots.remove(at: from), at: to)
        var cursor = first.at
        return slots.map { value, spacing in
            var step = value
            step.at = cursor
            cursor += spacing
            return step
        }
    }
}
