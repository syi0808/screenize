import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Headless Macs can lack a working VideoToolbox session. When installed, FFmpeg
/// handles codecs only. Camera evaluation still comes from the same take and plan.
struct SoftwareRender {
    let movie: URL
    let take: Take
    let width: Int
    let height: Int
    let fps: Int
    let audioTracks: Int

    static var executable: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }).map { URL(fileURLWithPath: $0) }
    }

    private var frameSize: Int { width * height * 4 }
    private var dimensions: String { "\(width)x\(height)" }
    private var error: StudioError { StudioError("Software codec failed to process the movie.", code: "codec_error") }

    private func process(_ arguments: [String], input: Pipe? = nil, output: Pipe? = nil) throws -> Process {
        guard let executable = Self.executable else { throw error }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-n"] + arguments
        process.standardInput = input ?? Pipe()
        process.standardOutput = output ?? Pipe()
        try process.run()
        return process
    }

    private func read(_ handle: FileHandle) throws -> Data? {
        var bytes = Data()
        while bytes.count < frameSize {
            guard let next = try handle.read(upToCount: frameSize - bytes.count), !next.isEmpty else {
                if bytes.isEmpty { return nil }
                throw error
            }
            bytes.append(next)
        }
        return bytes
    }

    private func decode(start: Double, count: Int, rate: Double, emit: (Data) throws -> Void) throws {
        let pipe = Pipe()
        let filters = "setpts=(PTS-STARTPTS)/\(rate),fps=\(fps),scale=\(width):\(height),tpad=stop_mode=clone:stop=\(count)"
        let decoder = try process([
            "-ss", String(start), "-protocol_whitelist", "file,pipe", "-i", movie.path, "-an", "-vf", filters,
            "-frames:v", String(count), "-pix_fmt", "rgba", "-f", "rawvideo", "pipe:1"
        ], output: pipe)
        defer {
            if decoder.isRunning { decoder.terminate() }
            try? pipe.fileHandleForReading.close()
        }
        for _ in 0..<count {
            try Task.checkCancellation()
            guard let bytes = try read(pipe.fileHandleForReading) else { throw error }
            try emit(bytes)
        }
        decoder.waitUntilExit()
        guard decoder.terminationStatus == 0 else { throw error }
    }

    private func audioArguments() -> [String] {
        guard audioTracks > 0 && !take.edit.style.muted else { return ["-an"] }
        var graph: [String] = []
        var outputs = ""
        for (index, clip) in take.edit.clips.enumerated() {
            var inputs = ""
            for track in 0..<audioTracks {
                let label = "[part\(index)_\(track)]"
                let rate = sqrt(clip.rate)
                graph.append("[1:a:\(track)]atrim=start=\(clip.start):end=\(clip.end),asetpts=PTS-STARTPTS," +
                             "atempo=\(rate),atempo=\(rate),apad,atrim=duration=\(clip.duration)\(label)")
                inputs += label
            }
            let mixed = "[clip\(index)]"
            graph.append("\(inputs)amix=inputs=\(audioTracks):duration=longest\(mixed)")
            outputs += mixed
        }
        graph.append("\(outputs)concat=n=\(take.edit.clips.count):v=0:a=1[mix]")
        return ["-protocol_whitelist", "file,pipe", "-i", movie.path, "-filter_complex", graph.joined(separator: ";"),
                "-map", "0:v", "-map", "[mix]", "-c:a", "aac"]
    }

    func export(to destination: URL) throws {
        let painter = try BitmapPainter(width: width, height: height, take: take)
        let input = Pipe()
        let encoder = try process([
            "-f", "rawvideo", "-pix_fmt", "rgba", "-s", dimensions, "-r", String(fps), "-i", "pipe:0"
        ] + audioArguments() + [
            "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", destination.path
        ], input: input)
        defer {
            try? input.fileHandleForWriting.close()
            if encoder.isRunning { encoder.terminate() }
        }
        var elapsed = 0.0
        var frame = 0
        for clip in take.edit.clips {
            elapsed += clip.duration
            let count = Int((elapsed * Double(fps)).rounded()) - frame
            guard count > 0 else { continue }
            try decode(start: clip.start, count: count, rate: clip.rate) { data in
                try autoreleasepool {
                    let result = try painter.draw(data, at: Double(frame) / Double(fps))
                    try input.fileHandleForWriting.write(contentsOf: result)
                    frame += 1
                }
            }
        }
        try input.fileHandleForWriting.close()
        encoder.waitUntilExit()
        guard encoder.terminationStatus == 0 else { throw error }
    }

    func frame(at time: Double, to url: URL) throws {
        let painter = try BitmapPainter(width: width, height: height, take: take)
        var cursor = 0.0
        for clip in take.edit.clips {
            defer { cursor += clip.duration }
            guard time < cursor + clip.duration else { continue }
            let source = clip.start + (time - cursor) * clip.rate
            try decode(start: min(source, clip.end - min(1 / Double(fps), clip.end - clip.start)), count: 1, rate: 1) { data in
                _ = try painter.draw(data, at: time)
                let output = NSMutableData()
                guard let image = painter.context.makeImage(),
                      let target = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw error }
                CGImageDestinationAddImage(target, image, nil)
                guard CGImageDestinationFinalize(target) else { throw error }
                try (output as Data).write(to: url, options: .withoutOverwriting)
            }
            return
        }
        throw error
    }
}

private final class BitmapPainter {
    let context: CGContext
    private let bounds: CGRect
    private let canvas: CGRect
    private let path: CGPath
    private let compositor: Compositor
    private let space = CGColorSpaceCreateDeviceRGB()
    private let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue

    init(width: Int, height: Int, take: Take) throws {
        guard (2...16384).contains(width), (2...16384).contains(height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: bitmap) else { throw StudioError("Cannot create frame buffer.") }
        self.context = context
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let style = take.edit.style
        canvas = bounds.insetBy(dx: bounds.width * style.inset, dy: bounds.height * style.inset)
        let radius = min(canvas.width, canvas.height) * style.corners
        path = CGPath(roundedRect: canvas, cornerWidth: radius, cornerHeight: radius, transform: nil)
        compositor = Compositor(take: take)
    }

    func draw(_ data: Data, at time: Double) throws -> Data {
        let width = context.width
        let height = context.height
        guard let provider = CGDataProvider(data: data as CFData), let bytes = context.data,
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmap), provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw StudioError("Cannot read the decoded frame.")
        }
        let colors = compositor.palette
        let gradientColors = [colors.0, colors.1].map { CGColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: gradientColors, locations: nil) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setShadow(offset: CGSize(width: 0, height: -canvas.height * 0.012), blur: canvas.height * 0.046)
        context.addPath(path)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.addPath(path)
        context.clip()
        let crop = compositor.plan.sample(at: time)
        let size = CGSize(width: canvas.width / crop.span, height: canvas.height / crop.span)
        let rect = CGRect(x: canvas.midX - crop.center.x * size.width, y: canvas.midY - crop.center.y * size.height,
                          width: size.width, height: size.height)
        context.draw(image, in: rect)
        if let ring = compositor.ring(at: time, bounds: bounds) {
            let x = rect.minX + ring.point.x * rect.width
            let y = rect.minY + ring.point.y * rect.height
            let radius = ring.radius - ring.stroke / 2
            context.setStrokeColor(CGColor(gray: 1, alpha: ring.alpha))
            context.setLineWidth(ring.stroke)
            context.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        if let cursor = compositor.pointer.image, let box = compositor.pointer.rect(at: time, in: rect, height: canvas.height) {
            context.draw(cursor, in: box)
        }
        return Data(bytesNoCopy: bytes, count: width * height * 4, deallocator: .none)
    }
}
