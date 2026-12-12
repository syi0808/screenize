import CoreImage
import Foundation

/// Used by the player, frame inspection and final render.
struct Compositor {
    let plan: CameraPlan
    let style: Style
    let clicks: [Step]
    let pointer: PointerOverlay

    init(take: Take) {
        plan = CameraPlan(take: take)
        style = take.edit.style
        let events = take.edit.timeline(take.events)
        pointer = PointerOverlay(events: take.mode == .replay ? events : [])
        clicks = events.filter { $0.kind.isClick || $0.kind == .drag }
    }

    func render(_ input: CIImage, at time: Double) -> CIImage {
        let bounds = input.extent
        let crop = plan.sample(at: time)
        let source = CGRect(x: bounds.minX + (crop.center.x - crop.span / 2) * bounds.width,
                            y: bounds.minY + (crop.center.y - crop.span / 2) * bounds.height,
                            width: bounds.width * crop.span, height: bounds.height * crop.span)
        let canvas = bounds.insetBy(dx: bounds.width * style.inset, dy: bounds.height * style.inset)
        let scale = canvas.width / source.width
        let transform = CGAffineTransform(translationX: canvas.minX, y: canvas.minY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -source.minX, y: -source.minY)
        var foreground = input.clampedToExtent().transformed(by: transform).cropped(to: canvas)
        if style.clicks {
            foreground = feedback(over: foreground, bounds: bounds, transform: transform, at: time)
        }
        if let image = pointer.image, let rect = pointer.rect(at: time, in: bounds.applying(transform), height: canvas.height) {
            let icon = CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / Double(image.width), y: rect.height / Double(image.height)))
            foreground = icon.composited(over: foreground).cropped(to: canvas)
        }
        guard style.inset > 0 || style.corners > 0 else { return foreground.cropped(to: bounds) }
        let radius = min(canvas.width, canvas.height) * style.corners
        let mask = rounded(canvas, radius: radius, color: .white).cropped(to: bounds)
        let shadow = rounded(canvas.offsetBy(dx: 0, dy: -canvas.height * 0.012), radius: radius,
                             color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.46))
            .applyingGaussianBlur(sigma: canvas.height * 0.023).cropped(to: bounds)
        let background = shadow.composited(over: gradient(bounds))
        return foreground.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
        ]).cropped(to: bounds)
    }

    private func feedback(over image: CIImage, bounds: CGRect, transform: CGAffineTransform, at time: Double) -> CIImage {
        guard let ring = ring(at: time, bounds: bounds) else { return image }
        let point = ring.point
        let radius = ring.radius
        let location = CGPoint(x: bounds.minX + bounds.width * point.x,
                               y: bounds.minY + bounds.height * point.y).applying(transform)
        let box = CGRect(x: location.x - radius, y: location.y - radius, width: 2 * radius, height: 2 * radius)
        let outer = rounded(box, radius: radius, color: CIColor(red: 1, green: 1, blue: 1, alpha: ring.alpha))
        let inner = rounded(box.insetBy(dx: ring.stroke, dy: ring.stroke), radius: radius, color: .white)
        let overlay = outer.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: inner])
        return overlay.composited(over: image).cropped(to: image.extent)
    }

    struct Ring {
        let point: NormalizedPoint
        let radius: Double
        let stroke: Double
        let alpha: Double
    }

    func ring(at time: Double, bounds: CGRect) -> Ring? {
        let index = clicks.lastIndexBefore(time, by: \.at)
        guard style.clicks, index >= 0, let point = clicks[index].point else { return nil }
        let progress = (time - clicks[index].at) / 0.42
        guard progress < 1 else { return nil }
        let size = min(bounds.height, bounds.width)
        let radius = size * (0.011 + 0.036 * (1 - pow(1 - progress, 3)))
        return Ring(point: point, radius: radius, stroke: size * 0.0035, alpha: 0.92 * (1 - progress))
    }

    private func rounded(_ box: CGRect, radius: Double, color: CIColor) -> CIImage {
        CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: box), "inputRadius": min(radius, min(box.width, box.height) / 2),
            "inputColor": color
        ])?.outputImage ?? CIImage(color: color).cropped(to: box)
    }

    var palette: (CIColor, CIColor) {
        let colors: (CIColor, CIColor)
        switch style.backdrop {
        case .indigo: colors = (.init(red: 0.16, green: 0.16, blue: 0.42), .init(red: 0.62, green: 0.55, blue: 0.99))
        case .dusk: colors = (.init(red: 0.31, green: 0.10, blue: 0.29), .init(red: 1, green: 0.62, blue: 0.40))
        case .lagoon: colors = (.init(red: 0.02, green: 0.21, blue: 0.26), .init(red: 0.37, green: 0.86, blue: 0.76))
        case .charcoal: colors = (.init(red: 0.06, green: 0.07, blue: 0.08), .init(red: 0.22, green: 0.23, blue: 0.26))
        case .paper: colors = (.init(red: 0.78, green: 0.80, blue: 0.86), .init(red: 0.98, green: 0.98, blue: 1))
        }
        return colors
    }

    private func gradient(_ bounds: CGRect) -> CIImage {
        let colors = palette
        return CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: bounds.minX, y: bounds.minY), "inputColor0": colors.0,
            "inputPoint1": CIVector(x: bounds.maxX, y: bounds.maxY), "inputColor1": colors.1
        ])?.outputImage?.cropped(to: bounds) ?? CIImage(color: colors.0).cropped(to: bounds)
    }
}
