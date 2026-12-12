import XCTest

final class CameraTests: XCTestCase {
    let left = NormalizedPoint(x: 0.12, y: 0.81)
    let right = NormalizedPoint(x: 0.92, y: 0.07)
    let settings = CameraSettings(strength: 2)

    private func build(_ events: [Step]) -> CameraPlan {
        CameraPlan(events: events, duration: 12, settings: settings)
    }

    func testPassiveMotionAndScrollingNeverStartShots() {
        let plan = build([Step(at: 0, kind: .move, point: left), Step(at: 1, kind: .wait),
                          Step(at: 2, kind: .scroll, point: right, delta: 100)])
        XCTAssertTrue(plan.keys.isEmpty)
        XCTAssertEqual(plan.sample(at: 1), .full)
    }

    func testFirstClickAtZeroEasesIn() {
        let plan = build([Step(at: 0, kind: .click, point: left)])
        XCTAssertEqual(plan.sample(at: 0), .full)
        XCTAssertLessThan(plan.sample(at: 0.01).zoom, 1.01)
        XCTAssertEqual(plan.sample(at: 0.5).zoom, 2)
    }

    func testAnticipateHoldAndRelease() {
        let plan = build([Step(at: 2, kind: .click, point: left), Step(at: 2.4, kind: .doubleClick, point: left),
                          Step(at: 3, kind: .text, duration: 1.7), Step(at: 5.2, kind: .scroll, point: left, delta: 300)])
        XCTAssertEqual(plan.automatic.count, 1)
        XCTAssertGreaterThan(plan.sample(at: 1.85).zoom, 1.7)
        XCTAssertEqual(plan.sample(at: 2).zoom, 2)
        XCTAssertEqual(plan.sample(at: 2.2), plan.sample(at: 6.3))
        XCTAssertEqual(plan.sample(at: 8), .full)
    }

    func testRapidCrossScreenBurstAndLongDragStayWide() {
        let plan = build([Step(at: 1.2, kind: .click, point: left), Step(at: 1.5, kind: .click, point: right),
                          Step(at: 7, kind: .drag, duration: 1, point: right, to: left)])
        for tick in 0...720 { XCTAssertEqual(plan.sample(at: Double(tick) / 60), .full) }
    }

    func testPanBetweenRelatedShotsWithoutReset() {
        let plan = build([Step(at: 2, kind: .click, point: left), Step(at: 3.25, kind: .rightClick, point: right)])
        XCTAssertEqual(plan.automatic.count, 2)
        XCTAssertLessThan(plan.sample(at: 2).center.x, 0.4)
        XCTAssertGreaterThan(plan.sample(at: 3.25).center.x, 0.6)
        for tick in 120...195 { XCTAssertEqual(plan.sample(at: Double(tick) / 60).zoom, 2, accuracy: 1e-7) }
    }

    func testBoundsAndRandomAccessAtDifferentRates() {
        let points = [left, right, NormalizedPoint(x: 0, y: 0), NormalizedPoint(x: 1, y: 1)]
        let plan = build(points.enumerated().map { Step(at: 0.9 + Double($0.offset) * 1.2, kind: .click, point: $0.element) })
        let frames = (0...360).map { plan.sample(at: Double($0) / 30) }
        for tick in (0...720).reversed() {
            let frame = plan.sample(at: Double(tick) / 60)
            if tick.isMultiple(of: 2) { XCTAssertEqual(frames[tick / 2], frame) }
            for value in [frame.center.x, frame.center.y] {
                XCTAssertGreaterThanOrEqual(value - frame.span / 2, -1e-9)
                XCTAssertLessThanOrEqual(value + frame.span / 2, 1.00000001)
            }
        }
        for (a, b) in zip(plan.keys, plan.keys.dropFirst()) { XCTAssertLessThan(a.time, b.time) }
    }

    func testManualOverrideWinsAndEasesBack() {
        var config = settings
        config.manual = [Focus(start: 1, end: 2.2, center: right, zoom: 1)]
        let plan = CameraPlan(events: [Step(at: 1, kind: .click, point: left)], duration: 5, settings: config)
        XCTAssertEqual(plan.sample(at: 1).zoom, 2)
        XCTAssertEqual(plan.sample(at: 1.6), .full)
        XCTAssertEqual(plan.sample(at: 2.2).zoom, 2)
    }

    func testDisabledAutoStillRendersManual() {
        let config = CameraSettings(automatic: false, manual: [Focus(start: 2, end: 3, center: right, zoom: 3)])
        let plan = CameraPlan(events: [Step(at: 1, kind: .click, point: left)], duration: 5, settings: config)
        XCTAssertEqual(plan.sample(at: 1), .full)
        XCTAssertEqual(plan.sample(at: 2.5).zoom, 3, accuracy: 1e-7)
    }

    func testTimelineReordersCutsRepeatsAndRetime() throws {
        let edit = Edit(clips: [Clip(start: 4, end: 6, rate: 2), Clip(start: 0, end: 2), Clip(start: 4, end: 6)])
        let events = [Step(at: 1, kind: .click, point: left), Step(at: 2, kind: .click, point: right),
                      Step(at: 5, kind: .drag, duration: 3, point: left, to: right)]
        let mapped = edit.timeline(events)
        XCTAssertEqual(mapped.map(\.at), [0.5, 2, 4])
        XCTAssertEqual(mapped.map(\.length), [0.5, 0, 1])
        XCTAssertEqual(try edit.split(at: 0.5).first?.end, 5)
        XCTAssertThrowsError(try edit.split(at: 1))
    }

    func testControlBoundsKeepBothSidesOfWideInputVisible() throws {
        let area = ControlArea(low: NormalizedPoint(x: 0.18, y: 0.40), high: NormalizedPoint(x: 0.74, y: 0.48))
        let step = Step(at: 2, kind: .click, point: NormalizedPoint(x: 0.19, y: 0.45), area: area)
        try Scenario.validate([step])
        let crop = build([step]).sample(at: 2)
        XCTAssertLessThan(crop.zoom, 2)
        XCTAssertLessThanOrEqual(crop.center.x - crop.span / 2, area.low.x)
        XCTAssertGreaterThanOrEqual(crop.center.x + crop.span / 2, area.high.x)
        var broken = step
        broken.point = right
        XCTAssertThrowsError(try Scenario.validate([broken]))
    }

    func testReplayPointerArrivesWithClickAndFollowsDrag() throws {
        let track = PointerTrack(events: [Step(at: 1, kind: .click, point: left),
                                          Step(at: 3, kind: .drag, duration: 1, point: left, to: right)])
        XCTAssertEqual(track.position(at: 1), left)
        XCTAssertEqual(track.position(at: 2), left)
        let half = try XCTUnwrap(track.position(at: 3.5))
        XCTAssertEqual(half.x, (left.x + right.x) / 2, accuracy: 0.0001)
        XCTAssertEqual(track.position(at: 4), right)
        XCTAssertEqual(track.position(at: 1), left)
        XCTAssertNil(PointerTrack(events: []).position(at: 10))
    }

    func testClickFeedbackUsesEditedTime() {
        let clip = Clip(start: 1, end: 3, rate: 2)
        let take = Take(id: UUID(), mode: .replay, source: "demo", mediaPath: "ignored", duration: 3,
                        events: [Step(at: 2, kind: .click, point: right)], edit: Edit(clips: [clip]))
        let renderer = Compositor(take: take)
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 720)
        XCTAssertNil(renderer.ring(at: 0.4, bounds: frame))
        XCTAssertEqual(renderer.ring(at: 0.55, bounds: frame)?.point, right)
        XCTAssertNil(renderer.ring(at: 0.95, bounds: frame))
        XCTAssertNotNil(renderer.pointer.image)
    }

    func testConfirmationInsideFormDoesNotReframe() {
        let area = ControlArea(low: NormalizedPoint(x: 0.30, y: 0.48), high: NormalizedPoint(x: 0.70, y: 0.54))
        let field = Step(at: 2, kind: .text, duration: 1.5, point: .middle, text: "Sample", area: area)
        let button = Step(at: 4, kind: .click, point: NormalizedPoint(x: 0.65, y: 0.36))
        let plan = build([field, button])
        XCTAssertEqual(plan.automatic.count, 1)
        XCTAssertEqual(plan.sample(at: 2.5), plan.sample(at: 4))
        let pointer = PointerTrack(events: [field, button])
        XCTAssertNil(pointer.position(at: 2.5))
        XCTAssertEqual(pointer.position(at: 4), button.point)
    }
}
