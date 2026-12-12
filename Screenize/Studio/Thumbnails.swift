import AVFoundation
import SwiftUI

struct SourceStill: View {
    var url: URL?
    var time: Double
    var size: Int
    @State private var image: CGImage?

    var body: some View {
        Color(nsColor: .underPageBackgroundColor)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
            .clipped().accessibilityHidden(true)
            .task(id: Thumbnail(url: url, time: time, size: size)) {
                image = nil
                guard let url else { return }
                let frame = await Frames.shared.read(url: url, time: time, size: size)
                if !Task.isCancelled { image = frame }
            }
    }
}

private struct Thumbnail: Hashable {
    let url: URL?
    let time: Double
    let size: Int
}

private actor Frames {
    static let shared = Frames()
    private let cache = NSCache<NSString, CGImage>()

    private init() { cache.totalCostLimit = 48 * 1_024 * 1_024 }

    func read(url: URL, time: Double, size: Int) async -> CGImage? {
        let key = "\(url.path)|\(time)|\(size)" as NSString
        if let existing = cache.object(forKey: key) { return existing }
        guard !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size, height: size)
        generator.requestedTimeToleranceBefore = .studio(0.08)
        generator.requestedTimeToleranceAfter = .studio(0.08)
        let result = try? await StillDecoder.shared.frame(generator, url: url, time: time)
        guard !Task.isCancelled else { return nil }
        let image: CGImage
        if let frame = result {
            image = frame
        } else {
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let natural = try? await track.load(.naturalSize),
                  let orientation = try? await track.load(.preferredTransform), !Task.isCancelled else { return nil }
            let rect = CGRect(origin: .zero, size: natural).applying(orientation)
            let longest = max(rect.width, rect.height)
            guard longest.isFinite, longest > 0 else { return nil }
            let width = max(1, Int((rect.width / longest * CGFloat(size)).rounded()))
            let height = max(1, Int((rect.height / longest * CGFloat(size)).rounded()))
            guard let frame = softwareFrame(url: url, time: time, width: width, height: height) else { return nil }
            await StillDecoder.shared.useSoftware(for: url)
            image = frame
        }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private func softwareFrame(url: URL, time: Double, width: Int, height: Int) -> CGImage? {
        guard let executable = SoftwareRender.executable else { return nil }
        let pipe = Pipe()
        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-loglevel", "error", "-nostdin", "-ss", String(time), "-protocol_whitelist", "file,pipe",
            "-i", url.path, "-frames:v", "1", "-vf", "scale=\(width):\(height)",
            "-pix_fmt", "rgba", "-f", "rawvideo", "pipe:1"
        ]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, data.count == width * height * 4,
              let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
