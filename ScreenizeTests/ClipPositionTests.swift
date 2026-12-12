import XCTest

final class ClipPositionTests: XCTestCase {
    private let cuts = [
        Clip(start: 4, end: 8, rate: 2),
        Clip(start: 1, end: 3, rate: 0.5),
        Clip(start: 4, end: 8)
    ]

    func testTargetPreviewUsesSourceTimeAfterCutAndRateChange() {
        XCTAssertEqual(ClipPosition.resolve(1, in: cuts), .init(index: 0, sourceTime: 6))
        XCTAssertEqual(ClipPosition.resolve(3, in: cuts), .init(index: 1, sourceTime: 1.5))
        XCTAssertEqual(ClipPosition.resolve(8, in: cuts), .init(index: 2, sourceTime: 6))
    }

    func testSeamsSelectIncomingClipAndTimelineBoundsClamp() {
        XCTAssertEqual(ClipPosition.resolve(2, in: cuts), .init(index: 1, sourceTime: 1))
        XCTAssertEqual(ClipPosition.resolve(6, in: cuts), .init(index: 2, sourceTime: 4))
        XCTAssertEqual(ClipPosition.resolve(-3, in: cuts), .init(index: 0, sourceTime: 4))
        XCTAssertEqual(ClipPosition.resolve(11, in: cuts), .init(index: 2, sourceTime: 8))
        XCTAssertNil(ClipPosition.resolve(.nan, in: cuts))
        XCTAssertNil(ClipPosition.resolve(0, in: []))
    }

    func testSplittingAtPlayheadPreservesSourceFrameAndSelectsNewClip() throws {
        let split = try Edit(clips: cuts).split(at: 4)
        let frame = try XCTUnwrap(ClipPosition.resolve(4, in: split))
        XCTAssertEqual(frame.index, 2)
        XCTAssertEqual(frame.sourceTime, ClipPosition.resolve(4, in: cuts)?.sourceTime)
    }
}
