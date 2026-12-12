import Foundation

/// Replays do not capture a physical mouse. Animate the pointer in source space
/// from the actual dispatch timestamps, including travel, presses and drags.
struct PointerTrack {
    private struct Key {
        var time: Double
        var position: NormalizedPoint
    }

    private var keys: [Key] = []
    private let typing: [Step]

    init(events: [Step]) {
        typing = events.filter { $0.kind == .text && $0.length >= 0.15 }
        for event in events {
            guard event.kind.usesPoint && event.kind != .focus, let target = event.point else { continue }
            let previous = keys.last ?? Key(time: 0, position: .middle)
            let distance = hypot(previous.position.x - target.x, previous.position.y - target.y)
            let travel = min(0.64, 0.18 + 0.5 * distance)
            let explicitMove = event.kind == .move
            let start = max(previous.time, explicitMove ? event.at : event.at - travel)
            add(time: start, point: previous.position)
            add(time: explicitMove ? event.end : event.at, point: target)
            if event.kind == .drag, let destination = event.to {
                add(time: event.end, point: destination)
            } else if !explicitMove {
                add(time: event.end, point: target)
            }
        }
    }

    private mutating func add(time: Double, point: NormalizedPoint) {
        if let last = keys.last, last.time >= time {
            keys[keys.count - 1].position = point
        } else {
            keys.append(Key(time: time, position: point))
        }
    }

    func position(at time: Double) -> NormalizedPoint? {
        guard !keys.isEmpty else { return nil }
        let textIndex = typing.lastIndexBefore(time, by: \.at)
        if textIndex >= 0 && time < typing[textIndex].end { return nil }
        let index = keys.lastIndexBefore(time, by: \.time)
        guard index >= 0 else { return keys.first?.position }
        let current = keys[index]
        guard index + 1 < keys.count else { return current.position }
        let next = keys[index + 1]
        let t = (time - current.time) / (next.time - current.time)
        return current.position.mixed(with: next.position, fraction: t * t * (3 - 2 * t))
    }
}
