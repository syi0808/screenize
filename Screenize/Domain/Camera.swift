import Foundation

/// Interpolate the crop edges together. Every intermediate rectangle stays in the source.
struct Viewport: Codable, Equatable, Sendable {
    var center: NormalizedPoint
    var span: Double
    var zoom: Double { 1 / span }

    static let full = Self(center: .middle, zoom: 1)

    init(center: NormalizedPoint, zoom: Double) {
        span = 1 / max(1, zoom)
        let margin = span * 0.5
        self.center = NormalizedPoint(x: center.x.bounded(margin, 1 - margin),
                                      y: center.y.bounded(margin, 1 - margin))
    }

    func blend(_ other: Self, progress: Double) -> Self {
        let t = progress.bounded(0, 1)
        // Quintic minimum jerk. Zero velocity and acceleration at both cuts.
        let weight = t * t * t * (10 + t * (-15 + 6 * t))
        let width = span + (other.span - span) * weight
        return Self(center: center.mixed(with: other.center, fraction: weight), zoom: 1 / width)
    }
}

struct CameraKey: Codable, Equatable {
    var time: Double
    var crop: Viewport
}

struct CameraPlan: Codable, Equatable {
    let keys: [CameraKey]
    let automatic: [Focus]
    let manual: [Focus]

    init(events: [Step], duration: Double, settings: CameraSettings) {
        manual = settings.manual
        let beats = settings.automatic ? CameraPlanner.group(events, settings: settings) : []
        automatic = beats.enumerated().compactMap { index, beat in
            let next = index + 1 < beats.count ? beats[index + 1].start : duration
            let stop = min(duration, next, beat.end + settings.hold)
            guard stop > beat.start && beat.crop.zoom > 1 else { return nil }
            return Focus(start: beat.start, end: stop, center: beat.crop.center, zoom: beat.crop.zoom)
        }
        keys = CameraPlanner.schedule(beats, duration: duration, hold: settings.hold)
    }

    init(take: Take) {
        self.init(events: take.edit.timeline(take.events), duration: take.edit.duration, settings: take.edit.camera)
    }

    /// Pure random access. Seeking backwards, dropping frames and exporting use the same function.
    func sample(at time: Double) -> Viewport {
        let index = keys.lastIndexBefore(time, by: \.time)
        var frame = Viewport.full
        if index >= 0 {
            let left = keys[index]
            frame = left.crop
            if index + 1 < keys.count {
                let right = keys[index + 1]
                frame = left.crop.blend(right.crop, progress: (time - left.time) / (right.time - left.time))
            }
        }
        let position = manual.lastIndexBefore(time, by: \.start)
        guard position >= 0 else { return frame }
        let region = manual[position]
        guard time < region.end else { return frame }
        let ramp = min(0.38, (region.end - region.start) * 0.33)
        let weight = min(time - region.start, region.end - time) / ramp
        return frame.blend(Viewport(center: region.center, zoom: region.zoom), progress: weight)
    }
}

extension Array {
    func lastIndexBefore(_ time: Double, by key: KeyPath<Element, Double>) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if self[mid][keyPath: key] <= time {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low - 1
    }
}

private struct Beat {
    var start: Double
    var end: Double
    var low: NormalizedPoint
    var high: NormalizedPoint
    var strength: Double

    init(at time: Double, until end: Double, point: NormalizedPoint, strength: Double) {
        start = time
        self.end = end
        low = point
        high = point
        self.strength = strength
    }

    mutating func include(_ point: NormalizedPoint) {
        low.x = min(low.x, point.x)
        low.y = min(low.y, point.y)
        high.x = max(high.x, point.x)
        high.y = max(high.y, point.y)
    }

    var spread: Double { max(high.x - low.x, high.y - low.y) }
    var crop: Viewport {
        // Leave 16% on each side of the action. Large drags stay wide.
        let zoom = min(strength, 0.68 / max(0.0001, spread))
        guard zoom >= 1.08 else { return .full }
        // A narrow strip left at an edge often cuts through the menu bar or sidebar.
        let span = 1 / zoom
        func align(_ axis: Double) -> Double {
            if axis < 0.59 * span { return span / 2 }
            if 1 - axis < 0.59 * span { return 1 - span / 2 }
            return axis
        }
        let midpoint = low.mixed(with: high, fraction: 0.5)
        return Viewport(center: NormalizedPoint(x: align(midpoint.x), y: align(midpoint.y)), zoom: zoom)
    }

    func containsWithMargin(_ next: Self) -> Bool {
        let view = crop
        guard view.zoom > 1 else { return false }
        let radius = view.span * 0.405
        return next.low.x >= view.center.x - radius && next.high.x <= view.center.x + radius &&
            next.low.y >= view.center.y - radius && next.high.y <= view.center.y + radius
    }
}

private enum CameraPlanner {
    static func group(_ steps: [Step], settings: CameraSettings) -> [Beat] {
        var result: [Beat] = []
        var previousPoint: NormalizedPoint?
        for step in steps {
            guard step.kind != .wait && step.kind != .move else { continue }
            guard let point = step.point ?? previousPoint else { continue }
            if step.kind == .scroll {
                // Reading a page sustains an existing view, but scrolling alone never starts one.
                if let last = result.last, step.at - last.end < settings.hold,
                   abs(last.crop.center.x - point.x) <= last.crop.span * 0.44,
                   abs(last.crop.center.y - point.y) <= last.crop.span * 0.44 {
                    result[result.count - 1].end = max(last.end, step.end)
                }
                continue
            }
            previousPoint = step.to ?? point
            var next = Beat(at: step.at, until: step.end, point: point, strength: settings.strength)
            if let area = step.area {
                next.include(area.low)
                next.include(area.high)
            }
            if let destination = step.to { next.include(destination) }
            if var prior = result.last {
                let gap = step.at - prior.end
                if gap < settings.hold && prior.containsWithMargin(next) {
                    // Preserve the framing of an input area when the next action already fits.
                    prior.end = max(prior.end, next.end)
                    result[result.count - 1] = prior
                    continue
                }
                prior.include(next.low)
                prior.include(next.high)
                // Don't chase rapid changes across the screen. Use one wider framing instead.
                if gap < 0.52 || (gap < settings.hold && prior.spread * settings.strength <= 0.53) {
                    prior.end = max(prior.end, next.end)
                    result[result.count - 1] = prior
                    continue
                }
            }
            result.append(next)
        }
        return result
    }

    static func schedule(_ beats: [Beat], duration: Double, hold: Double) -> [CameraKey] {
        var output: [CameraKey] = []
        func place(_ time: Double, _ crop: Viewport) {
            let key = CameraKey(time: time.bounded(0, duration), crop: crop)
            if let last = output.last, key.time <= last.time {
                if last.time == key.time { output[output.count - 1] = key }
                return
            }
            output.append(key)
        }
        var previous: Beat?
        for beat in beats {
            let target = beat.crop
            if let last = previous, beat.start - last.end < hold + 1.28 {
                let free = beat.start - last.end
                let distance = hypot(last.crop.center.x - target.center.x, last.crop.center.y - target.center.y)
                let pan = min(free * 0.92, 0.46 + distance * 0.55)
                place(beat.start - pan, last.crop)
            } else {
                if let last = previous {
                    place(last.end + hold, last.crop)
                    place(last.end + hold + 0.6, .full)
                }
                place(beat.start - 0.63, .full)
            }
            // On early clicks, prefer a gentle opening over a single-frame snap.
            let arrival = max(beat.start, 0.42)
            place(arrival, target)
            previous = beat
        }
        if let last = previous {
            place(max(0.42, last.end + hold), last.crop)
            if duration > last.end + hold + 0.6 { place(last.end + hold + 0.6, .full) }
        }
        return output
    }
}
