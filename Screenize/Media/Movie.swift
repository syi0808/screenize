import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension CMTime {
    static func studio(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60_000) }
}

struct Movie {
    let composition: AVMutableComposition
    let filters: AVVideoComposition
    let duration: Double
    private let software: SoftwareRender

    static func inspect(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw StudioError("The file has no video track.", code: "missing_video")
        }
        let duration = try await track.load(.timeRange).duration.seconds
        try require(duration.isFinite && duration >= 0.01, "The movie is empty.")
        return duration
    }

    init(store: ProjectStore, take: Take) async throws {
        try take.edit.validate(mediaDuration: take.duration)
        let input = AVURLAsset(url: try store.checkedFile(take.mediaPath))
        let composition = AVMutableComposition()
        guard let source = try await input.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw StudioError("The recording is missing or unreadable.", code: "missing_video")
        }
        let original = try await source.load(.timeRange)
        video.preferredTransform = try await source.load(.preferredTransform)
        var audio: [(AVAssetTrack, AVMutableCompositionTrack, CMTimeRange)] = []
        if !take.edit.style.muted {
            for track in try await input.loadTracks(withMediaType: .audio) {
                guard let channel = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw StudioError("Cannot create an audio track.") }
                audio.append((track, channel, try await track.load(.timeRange)))
            }
        }
        var cursor = CMTime.zero
        for clip in take.edit.clips {
            let range = CMTimeRange(start: original.start + .studio(clip.start), end: min(original.end, original.start + .studio(clip.end)))
            try video.insertTimeRange(range, of: source, at: cursor)
            let target = CMTime.studio(clip.duration)
            video.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: target)
            for (sourceAudio, channel, available) in audio {
                let part = CMTimeRangeGetIntersection(range, otherRange: available)
                guard !part.isEmpty && part.isValid else { continue }
                let offset = cursor + .studio((part.start - range.start).seconds / clip.rate)
                try channel.insertTimeRange(part, of: sourceAudio, at: offset)
                channel.scaleTimeRange(CMTimeRange(start: offset, duration: part.duration),
                                       toDuration: .studio(part.duration.seconds / clip.rate))
            }
            cursor = CMTimeAdd(cursor, target)
        }
        let renderer = Compositor(take: take)
        let videoComposition = AVMutableVideoComposition(asset: composition) { request in
            let frame = renderer.render(request.sourceImage, at: request.compositionTime.seconds)
            request.finish(with: frame, context: nil)
        }
        let fps = try await source.load(.nominalFrameRate)
        videoComposition.frameDuration = CMTime(value: 1, timescale: fps > 40 ? 60 : 30)
        software = SoftwareRender(movie: input.url, take: take, width: Int(videoComposition.renderSize.width),
                                  height: Int(videoComposition.renderSize.height), fps: fps > 40 ? 60 : 30, audioTracks: audio.count)
        self.filters = videoComposition
        self.composition = composition
        duration = cursor.seconds
    }

    func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = filters
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    func still(at time: Double, maximumSize: CGSize = .zero) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: composition)
        generator.videoComposition = filters
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = .studio(1.0 / 30)
        generator.requestedTimeToleranceAfter = .studio(1.0 / 30)
        do {
            return try await StillDecoder.shared.frame(generator, url: software.movie, time: time)
        } catch {
            try Task.checkCancellation()
            guard SoftwareRender.executable != nil else { throw error }
            let image = try software.still(at: time)
            await StillDecoder.shared.useSoftware(for: software.movie)
            return image
        }
    }

    func frame(at time: Double, to url: URL) async throws {
        try require(time >= 0 && time < duration && url.pathExtension.lowercased() == "png",
                    "Expected a time inside the edit and a .png path.")
        let image = try await still(at: time)
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioError("Cannot initialize PNG encoding.")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw StudioError("Cannot encode PNG.") }
        try (data as Data).write(to: url, options: .withoutOverwriting)
    }

    func export(to url: URL) async throws {
        let format = url.pathExtension.lowercased()
        try require(["mp4", "mov"].contains(format), "Export to .mp4 or .mov.")
        try require(!FileManager.default.fileExists(atPath: url.path), "Choose a new output path.")
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw StudioError("No compatible export session.")
        }
        let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(format)")
        defer { try? FileManager.default.removeItem(at: staging) }
        export.outputFileType = format == "mov" ? .mov : .mp4
        export.outputURL = staging
        export.videoComposition = filters
        export.audioTimePitchAlgorithm = .timeDomain
        export.shouldOptimizeForNetworkUse = true
        // AVAssetExportSession explicitly permits cancellation from a concurrent queue.
        let cancellation = ExportCancellation(session: export)
        await withTaskCancellationHandler {
            await export.export()
        } onCancel: {
            cancellation.session.cancelExport()
        }
        try Task.checkCancellation()
        if export.status != .completed {
            guard SoftwareRender.executable != nil else {
                throw export.error ?? StudioError("Export failed.", code: "export_error")
            }
            try? FileManager.default.removeItem(at: staging)
            try software.export(to: staging)
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: staging, to: url)
    }
}

private struct ExportCancellation: @unchecked Sendable {
    let session: AVAssetExportSession
}

/// Serialize still requests across the poster, filmstrip and inspector. An actor alone
/// allows the next request to enter while the generator is suspended. Once a working
/// fallback is found for a movie, avoid opening a failing decoder for every thumbnail.
actor StillDecoder {
    static let shared = StillDecoder()
    private let software = NSCache<NSURL, NSNumber>()
    // Headless sessions can expose VideoToolbox capabilities without a usable render device.
    private let softwareOnly = MTLCreateSystemDefaultDevice() == nil && SoftwareRender.executable != nil
    private var tail: Task<Void, Never>?

    private init() { software.countLimit = 64 }

    func useSoftware(for url: URL) {
        software.setObject(true, forKey: url as NSURL)
    }

    func frame(_ generator: AVAssetImageGenerator, url: URL, time: Double) async throws -> CGImage {
        try Task.checkCancellation()
        if softwareOnly { throw StudioError("No Metal device available for preview.") }
        let previous = tail
        let task = Task {
            await previous?.value
            try Task.checkCancellation()
            if software.object(forKey: url as NSURL) != nil { throw StudioError("Using software decoding.") }
            return try await generator.image(at: .studio(time)).image
        }
        tail = Task { _ = await task.result }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
