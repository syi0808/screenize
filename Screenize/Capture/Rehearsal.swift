import AppKit
import Foundation

struct Rehearsal {
    private(set) var events: [Step] = []
    private var down: Step?
    private var lastPointer: NormalizedPoint?

    mutating func press(_ point: NormalizedPoint, at time: Double, right: Bool, area: ControlArea? = nil) {
        lastPointer = point
        down = Step(at: time, kind: right ? .rightClick : .click, point: point, area: area)
    }

    mutating func release(_ point: NormalizedPoint, at time: Double) {
        defer { down = nil }
        guard var action = down, let origin = action.point else { return }
        let distance = hypot(point.x - origin.x, point.y - origin.y)
        action.duration = max(0, time - action.at)
        if distance > 0.008 && action.kind == .click {
            action.kind = .drag
            action.to = point
        } else if var last = events.last, last.kind == .click, action.kind == .click,
                  action.at - last.end < 0.33, let prior = last.point,
                  hypot(point.x - prior.x, point.y - prior.y) < 0.009 {
            last.kind = .doubleClick
            last.duration = time - last.at
            events[events.count - 1] = last
            return
        }
        lastPointer = point
        append(action)
    }

    mutating func scroll(_ point: NormalizedPoint, delta: Int, at time: Double) {
        guard delta != 0 else { return }
        if var last = events.last, last.kind == .scroll, time - last.end < 0.24,
           let previous = last.delta, (previous > 0) == (delta > 0), abs(previous + delta) <= 100_000 {
            last.delta = previous + delta
            last.duration = time - last.at
            events[events.count - 1] = last
        } else {
            append(Step(at: time, kind: .scroll, point: point, delta: delta))
        }
    }

    /// Never retain characters from keyboard monitoring. The author supplies demo text later.
    mutating func typing(at time: Double, key: String?) {
        if let key {
            append(Step(at: time, kind: .key, point: lastPointer, key: key))
        } else if let last = events.last, last.kind == .text, time - last.end < 0.88 {
            events[events.count - 1].duration = time - last.at
        } else {
            append(Step(at: time, kind: .text, point: lastPointer))
        }
    }

    mutating func resetGesture() { down = nil }

    private mutating func append(_ action: Step) {
        if let last = events.last, last.end > action.at {
            events[events.count - 1].duration = max(0, action.at - last.at)
        }
        events.append(action)
    }
}

@MainActor
final class InteractionMonitor {
    private var monitor: Any?
    private var rehearsal = Rehearsal()
    private let source: CaptureSource
    private let writer: StreamWriter
    private let mode: CaptureMode
    private var paused = false

    init(source: CaptureSource, writer: StreamWriter, mode: CaptureMode) {
        self.source = source
        self.writer = writer
        self.mode = mode
    }

    func start() {
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .scrollWheel]
        if mode == .rehearsal { mask.insert(.keyDown) }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
    }

    func pause(_ enabled: Bool) {
        paused = enabled
        rehearsal.resetGesture()
    }

    func stop() -> [Step] {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        return rehearsal.events.sorted { $0.at < $1.at }
    }

    private func handle(_ event: NSEvent) {
        guard !paused && writer.ready else { return }
        let time = writer.elapsed
        if event.type == .keyDown {
            guard mode == .rehearsal, let pid = source.process,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  event.modifierFlags.isDisjoint(with: [.command, .control]) else { return }
            let key = Scenario.keyCodes.first { $0.value == event.keyCode }?.key
            rehearsal.typing(at: time, key: key == "space" ? nil : key)
            return
        }
        guard let frame = source.currentFrame, let location = event.cgEvent?.location,
              let point = CoordinateConverter.normalized(location, in: frame) else {
            rehearsal.resetGesture()
            return
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            if let pid = source.process, event.cgEvent?.getIntegerValueField(.eventTargetUnixProcessID) != Int64(pid),
               NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { return }
            let bounds = ControlGeometry.area(at: location, inside: frame)
            rehearsal.press(point, at: time, right: event.type == .rightMouseDown, area: bounds)
        case .leftMouseUp, .rightMouseUp:
            rehearsal.release(point, at: time)
        case .scrollWheel:
            let multiplier = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            rehearsal.scroll(point, delta: Int((event.scrollingDeltaY * multiplier).rounded()), at: time)
        default: break
        }
    }
}
