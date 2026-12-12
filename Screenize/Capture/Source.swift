import AppKit
import CoreGraphics
import ScreenCaptureKit

enum CoordinateConverter {
    static func normalized(_ cgPoint: CGPoint, in frame: CGRect) -> NormalizedPoint? {
        guard frame.width > 0, frame.height > 0, frame.contains(cgPoint) else { return nil }
        return NormalizedPoint(x: (cgPoint.x - frame.minX) / frame.width, y: 1 - (cgPoint.y - frame.minY) / frame.height)
    }

    static func screen(_ point: NormalizedPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + min(frame.width - 1, point.x * frame.width),
                y: frame.minY + min(frame.height - 1, (1 - point.y) * frame.height))
    }
}

struct CaptureSource: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let window: CGWindowID?
    let process: pid_t?
    let bundle: String?

    var currentFrame: CGRect? {
        guard let window else { return frame }
        guard let row = Self.windows(.optionIncludingWindow, window).first,
              row[kCGWindowOwnerPID as String] as? pid_t == process else { return nil }
        return Self.bounds(row)
    }

    static func windows(_ options: CGWindowListOption, _ window: CGWindowID = 0) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(options, window) as? [[String: Any]] ?? []
    }

    static func bounds(_ row: [String: Any]) -> CGRect? {
        guard let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: values as CFDictionary)
    }
}

@MainActor
struct SourceCatalog {
    var sources: [CaptureSource] = []
    var filters: [String: SCContentFilter] = [:]

    static func fetch(requestAccess: Bool = false) async throws -> Self {
        guard CGPreflightScreenCaptureAccess() || (requestAccess && CGRequestScreenCaptureAccess()) else {
            throw StudioError("Allow Screen Recording in System Settings, then reopen Screenize.", code: "screen_permission")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter { $0.processID == pid }
        var catalog = Self()
        for (index, display) in content.displays.enumerated() {
            let id = "display:\(display.displayID)"
            catalog.sources.append(CaptureSource(id: id, name: "Display \(index + 1) · \(display.width) × \(display.height)",
                                                 frame: display.frame, window: nil, process: nil, bundle: nil))
            catalog.filters[id] = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        }
        for window in content.windows where window.windowLayer == 0 && window.isOnScreen {
            guard let app = window.owningApplication, app.processID != pid,
                  window.frame.width > 64, window.frame.height > 64 else { continue }
            let id = "window:\(window.windowID)"
            let title = (window.title ?? "").isEmpty ? app.applicationName : "\(app.applicationName) · \(window.title ?? "")"
            catalog.sources.append(CaptureSource(id: id, name: title, frame: window.frame, window: window.windowID,
                                                 process: app.processID, bundle: app.bundleIdentifier))
            catalog.filters[id] = SCContentFilter(desktopIndependentWindow: window)
        }
        return catalog
    }
}

struct CaptureOptions: Codable {
    var sourceID: String
    var mode: CaptureMode
    var systemAudio: Bool?
    var microphone: Bool?
    var fps: Int?
    var expectedBundle: String?
}
