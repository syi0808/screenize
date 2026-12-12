import Foundation

/// Project time counts edited seconds. The source frame depends on the cut and its playback rate.
struct ClipPosition: Equatable {
    let index: Int
    let sourceTime: Double

    static func resolve(_ time: Double, in clips: [Clip]) -> Self? {
        guard time.isFinite else { return nil }
        var offset = 0.0
        for (index, clip) in clips.enumerated() {
            let end = offset + clip.duration
            if time < end || index == clips.count - 1 {
                let source = clip.start + (time - offset) * clip.rate
                return Self(index: index, sourceTime: source.bounded(clip.start, clip.end))
            }
            offset = end
        }
        return nil
    }
}
