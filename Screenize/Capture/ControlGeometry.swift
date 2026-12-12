import ApplicationServices
import Foundation

/// Ask for position and size only. Titles, selected text and values stay in the target app.
enum ControlGeometry {
    static func area(at point: CGPoint, inside frame: CGRect) -> ControlArea? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        var match: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &match) == .success,
              let match else { return nil }
        AXUIElementSetMessagingTimeout(match, 0.08)
        var position = CGPoint.zero
        var size = CGSize.zero
        guard let origin = value(kAXPositionAttribute, of: match), let extent = value(kAXSizeAttribute, of: match),
              AXValueGetValue(origin, .cgPoint, &position), AXValueGetValue(extent, .cgSize, &size) else { return nil }
        let rect = CGRect(origin: position, size: size).intersection(frame)
        guard rect.contains(point), rect.width > 0, rect.height > 0,
              rect.width < frame.width * 0.72, rect.height < frame.height * 0.55 else { return nil }
        let low = NormalizedPoint(x: (rect.minX - frame.minX) / frame.width, y: (frame.maxY - rect.maxY) / frame.height)
        let high = NormalizedPoint(x: (rect.maxX - frame.minX) / frame.width, y: (frame.maxY - rect.minY) / frame.height)
        let bounds = ControlArea(low: low, high: high)
        return bounds.valid ? bounds : nil
    }

    private static func value(_ name: String, of element: AXUIElement) -> AXValue? {
        var object: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &object) == .success,
              let object, CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(object, to: AXValue.self)
    }
}
