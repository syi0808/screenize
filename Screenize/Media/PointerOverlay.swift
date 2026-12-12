import CoreGraphics
import Foundation

struct PointerOverlay {
    let track: PointerTrack
    let image: CGImage?

    init(events: [Step]) {
        track = PointerTrack(events: events)
        image = events.isEmpty ? nil : Self.cursor()
    }

    func rect(at time: Double, in source: CGRect, height: Double) -> CGRect? {
        guard let point = track.position(at: time) else { return nil }
        let scale = max(18, height * 0.042) / 80
        return CGRect(x: source.minX + point.x * source.width - scale * 7,
                      y: source.minY + point.y * source.height - scale * 72,
                      width: 64 * scale, height: 80 * scale)
    }

    private static func cursor() -> CGImage? {
        guard let context = CGContext(data: nil, width: 64, height: 80, bitsPerComponent: 8, bytesPerRow: 256,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.move(to: CGPoint(x: 7, y: 72))
        for point in [CGPoint(x: 54, y: 30), CGPoint(x: 34, y: 30), CGPoint(x: 44, y: 10),
                      CGPoint(x: 32, y: 5), CGPoint(x: 22, y: 26), CGPoint(x: 7, y: 12)] {
            context.addLine(to: point)
        }
        context.closePath()
        context.setFillColor(CGColor(gray: 0.07, alpha: 1))
        context.setLineWidth(4)
        context.setLineJoin(.round)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.drawPath(using: .fillStroke)
        return context.makeImage()
    }
}
