import AppKit
import ApplicationServices
import Foundation

/// A script can address one visible window. Re-check ownership between actions,
/// including during text entry, so a newly presented dialog stops the run.
@MainActor
final class Replay {
    private let source: CaptureSource
    private var interrupted = false
    private var escapeMonitor: Any?
    private var held: (CGMouseButton, CGPoint)?
    private var targetPID: pid_t
    private var start = 0.0

    init(source: CaptureSource, expectedBundle: String?, steps: [Step]) throws {
        try Scenario.validate(steps, forReplay: true)
        guard let pid = source.process, source.window != nil,
              let expectedBundle, !expectedBundle.isEmpty, source.bundle == expectedBundle else {
            throw StudioError("Replay requires the selected window and its expected bundle identifier.", code: "wrong_target")
        }
        guard AXIsProcessTrusted() else {
            throw StudioError("Allow Accessibility in System Settings to replay actions.", code: "accessibility_permission")
        }
        self.source = source
        targetPID = pid
    }

    func run(_ steps: [Step], clock: StreamWriter) async throws -> [Step] {
        guard let app = NSRunningApplication(processIdentifier: targetPID), app.bundleIdentifier == source.bundle else {
            throw StudioError("The target application is no longer running.")
        }
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.interrupted = true }
        }
        defer {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            release()
        }
        app.activate(options: [.activateIgnoringOtherApps])
        start = ProcessInfo.processInfo.systemUptime
        try await wait(until: 0.6)
        _ = try check()
        start = ProcessInfo.processInfo.systemUptime
        var recorded: [Step] = []
        for var step in steps {
            try await wait(until: step.at)
            if let error = clock.error { throw error }
            let time = clock.elapsed
            try await perform(step)
            step.at = time
            recorded.append(step)
        }
        try await wait(until: Scenario.duration(steps) + 0.7)
        return recorded
    }

    private func wait(until target: Double) async throws {
        while true {
            try Task.checkCancellation()
            if interrupted || CGEventSource.keyState(.combinedSessionState, key: 53) { throw CancellationError() }
            let remaining = start + target - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { return }
            try await Task.sleep(nanoseconds: UInt64(min(remaining, 0.035) * 1_000_000_000))
        }
    }

    private func check(point: CGPoint? = nil) throws -> CGRect {
        try Task.checkCancellation()
        guard !interrupted else { throw CancellationError() }
        let windows = CaptureSource.windows([.optionOnScreenOnly, .excludeDesktopElements])
        let top = windows.first { row in
            guard row[kCGWindowLayer as String] as? Int == 0 else { return false }
            if let point { return CaptureSource.bounds(row)?.contains(point) == true }
            return row[kCGWindowOwnerPID as String] as? pid_t == targetPID
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID,
              let top, top[kCGWindowNumber as String] as? CGWindowID == source.window,
              top[kCGWindowOwnerPID as String] as? pid_t == targetPID,
              let frame = CaptureSource.bounds(top), frame.width > 1, frame.height > 1 else {
            throw StudioError("Replay stopped because the target window changed or is covered.", code: "target_changed")
        }
        return frame
    }

    private func perform(_ step: Step) async throws {
        let frame = try check()
        switch step.kind {
        case .focus, .wait: return
        case .key:
            guard let code = Scenario.keyCodes[step.key ?? ""] else { throw StudioError("Unknown key.") }
            try sendKey(code, units: nil)
        case .text:
            let characters = Array(step.text ?? "")
            for (index, character) in characters.enumerated() {
                try await wait(until: step.at + step.length * Double(index) / Double(characters.count))
                _ = try check()
                try sendKey(0, units: Array(String(character).utf16))
            }
        default:
            guard let point = step.point else { throw StudioError("Missing pointer target.") }
            let location = CoordinateConverter.screen(point, in: frame)
            _ = try check(point: location)
            try await pointerAction(step, location: location, frame: frame)
        }
    }

    private func pointerAction(_ step: Step, location: CGPoint, frame: CGRect) async throws {
        let button: CGMouseButton = step.kind == .rightClick ? .right : .left
        if step.kind == .move, let origin = CGEvent(source: nil)?.location, frame.contains(origin) {
            try await travel(from: origin, to: location, step: step)
            return
        }
        try mouse(.mouseMoved, location)
        if step.kind == .scroll {
            try await scroll(step, at: location)
            return
        }
        guard step.kind.isClick || step.kind == .drag else { return }
        for count in 1...(step.kind == .doubleClick ? 2 : 1) {
            _ = try check(point: location)
            try mouse(button == .left ? .leftMouseDown : .rightMouseDown, location, button: button, count: count)
            held = (button, location)
            if let destination = step.to, step.kind == .drag {
                try await travel(from: location, to: CoordinateConverter.screen(destination, in: frame), step: step)
            } else if step.kind == .doubleClick {
                try await wait(until: step.at + min(0.15, step.length * 0.5) * Double(count))
            } else {
                try await wait(until: step.end)
            }
            release(count: count)
        }
    }

    private func scroll(_ step: Step, at location: CGPoint) async throws {
        guard let total = step.delta else { throw StudioError("Missing scroll distance.") }
        let frames = max(1, min(abs(total), Int(ceil(step.length * 60))))
        var sent = 0
        for frame in 1...frames {
            let t = Double(frame) / Double(frames)
            try await wait(until: step.at + step.length * Double(frame - 1) / Double(frames))
            _ = try check(point: location)
            let target = Int((Double(total) * t * t * (3 - 2 * t)).rounded())
            guard sent != target else { continue }
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: Int32(target - sent), wheel2: 0, wheel3: 0) else {
                throw StudioError("Cannot create scroll event.")
            }
            event.location = location
            event.postToPid(targetPID)
            sent = target
        }
    }

    private func travel(from origin: CGPoint, to end: CGPoint, step: Step) async throws {
        let frames = max(1, Int(ceil(step.length * 60)))
        for frame in 1...frames {
            let t = Double(frame) / Double(frames)
            try await wait(until: step.at + step.length * t)
            let value = t * t * (3 - 2 * t)
            let point = CGPoint(x: origin.x + (end.x - origin.x) * value, y: origin.y + (end.y - origin.y) * value)
            _ = try check(point: point)
            try mouse(held == nil ? .mouseMoved : .leftMouseDragged, point)
            if held != nil { held = (.left, point) }
        }
    }

    private func mouse(_ type: CGEventType, _ point: CGPoint, button: CGMouseButton = .left, count: Int = 1) throws {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            throw StudioError("Cannot create mouse event.")
        }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.postToPid(targetPID)
    }

    private func release(count: Int = 1) {
        if let (button, location) = held {
            try? mouse(button == .left ? .leftMouseUp : .rightMouseUp, location, button: button, count: count)
            held = nil
        }
    }

    private func sendKey(_ code: CGKeyCode, units: [UInt16]?) throws {
        for pressed in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: pressed) else {
                throw StudioError("Cannot create keyboard event.")
            }
            if let units { event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            event.postToPid(targetPID)
        }
    }
}
