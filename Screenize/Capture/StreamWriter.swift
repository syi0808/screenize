import AVFoundation
import Foundation
import ScreenCaptureKit

/// Audio and video share one serial callback queue and a common host clock.
final class StreamWriter: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "com.screenize.writer", qos: .userInitiated)
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private var system: AVAssetWriterInput?
    private var microphone: AVAssetWriterInput?
    private var started: CMTime?
    private var pausedAt: CMTime?
    private var removed = CMTime.zero
    private var failure: Error?
    private var closing = false

    static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    init(url: URL, config: SCStreamConfiguration, mic: Bool) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: config.width, AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(55_000_000, max(3_000_000, config.width * config.height * 6)),
                AVVideoMaxKeyFrameIntervalKey: 60
            ]
        ])
        super.init()
        try attach(video)
        if config.capturesAudio { system = try audioInput(channels: 2) }
        if mic { microphone = try audioInput(channels: 1) }
        guard writer.startWriting() else { throw writer.error ?? StudioError("Cannot initialize recorder.") }
    }

    private func attach(_ input: AVAssetWriterInput) throws {
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw StudioError("Unsupported recording format.") }
        writer.add(input)
    }

    private func audioInput(channels: Int) throws -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000 * channels
        ])
        try attach(input)
        return input
    }

    var elapsed: Double {
        queue.sync {
            guard let started else { return 0 }
            return max(0, ((pausedAt ?? Self.now) - started - removed).seconds)
        }
    }

    var error: Error? { queue.sync { failure } }
    var ready: Bool { queue.sync { started != nil } }

    func pause(_ enabled: Bool) {
        queue.sync {
            if enabled && pausedAt == nil {
                pausedAt = Self.now
            } else if !enabled, let pausedAt {
                removed = CMTimeAdd(removed, Self.now - pausedAt)
                self.pausedAt = nil
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [weak self] in self?.failure = error }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !closing, pausedAt == nil, failure == nil, buffer.isValid, buffer.dataReadiness == .ready else { return }
        let input: AVAssetWriterInput?
        if type == .screen {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]], let status = attachments.first?[.status] as? Int,
                status == SCFrameStatus.complete.rawValue, buffer.imageBuffer != nil else { return }
            input = video
            if started == nil {
                started = buffer.presentationTimeStamp
                writer.startSession(atSourceTime: buffer.presentationTimeStamp)
            }
        } else if type == .audio {
            input = system
        } else {
            input = microphone
        }
        guard let started, buffer.presentationTimeStamp - removed >= started,
              let input, input.isReadyForMoreMediaData else { return }
        do {
            let sample = try retime(buffer)
            if !input.append(sample) { failure = writer.error ?? StudioError("Cannot write a capture sample.") }
        } catch {
            failure = error
        }
    }

    private func retime(_ buffer: CMSampleBuffer) throws -> CMSampleBuffer {
        guard removed > .zero else { return buffer }
        var timing = try buffer.sampleTimingInfos()
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, removed)
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, removed)
            }
        }
        return try CMSampleBuffer(copying: buffer, withNewTiming: timing)
    }

    func finish(at time: CMTime) async throws {
        try queue.sync {
            closing = true
            if let failure { throw failure }
            guard let started else { throw StudioError("No frames were captured.") }
            writer.endSession(atSourceTime: max(started + .studio(0.05), (pausedAt ?? time) - removed))
            writer.inputs.forEach { $0.markAsFinished() }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StudioError("Recording failed.") }
    }

    func cancel() {
        queue.sync {
            closing = true
            if writer.status == .writing { writer.cancelWriting() }
        }
    }
}
