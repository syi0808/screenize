import XCTest

final class StudioTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: ProjectStore { ProjectStore(root.appendingPathComponent("Demo.screenize")) }
    private var source: URL { root.appendingPathComponent("source.mov") }
    private let click = Step(at: 1, kind: .click, point: .middle)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("media".utf8).write(to: source)
        try store.create(name: "Demo")
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testImmutableTakesAndIndependentScript() throws {
        let first = try store.add(media: source, duration: 5, events: [click], mode: .rehearsal, source: "Window", revision: 0)
        XCTAssertEqual(first.scenario, [click])
        let original = try XCTUnwrap(first.active)
        var edit = original.edit
        edit.clips = [Clip(start: 1, end: 3)]
        let steps = [Step(at: 8, kind: .wait, duration: 1)]
        try store.commit(Change(scenario: steps, edit: edit), revision: 1)
        let replay = try store.add(media: source, duration: 10, events: steps, mode: .replay, source: "Window", revision: 2)
        XCTAssertNotEqual(replay.activeID, original.id)
        XCTAssertEqual(replay.takes.count, 2)
        let restored = try store.commit(Change(takeID: original.id), revision: 3)
        XCTAssertEqual(restored.active?.edit, edit)
        XCTAssertEqual(restored.active?.events, [click])
        XCTAssertEqual(restored.scenario, steps)
        XCTAssertEqual(try store.load(), restored)
        let data = try Data(contentsOf: store.url.appendingPathComponent("project.json"))
        XCTAssertFalse(try XCTUnwrap(String(data: data, encoding: .utf8)).contains(root.path))
    }

    func testStaleRevisionPreservesProjectAndDoesNotLeaveMovie() throws {
        try store.commit(Change(name: "Updated"), revision: 0)
        XCTAssertThrowsError(try store.commit(Change(name: "Outdated"), revision: 0)) { error in
            XCTAssertEqual((error as? StudioError)?.code, "revision_conflict")
        }
        XCTAssertThrowsError(try store.add(media: source, duration: 2, events: [], mode: .replay, source: "", revision: 0))
        XCTAssertEqual(try store.load().name, "Updated")
        let files = try FileManager.default.contentsOfDirectory(atPath: store.url.appendingPathComponent("recording").path)
        XCTAssertTrue(files.isEmpty)
    }

    func testAtomicValidationRejectsInvalidEdits() throws {
        let project = try store.add(media: source, duration: 3, events: [], mode: .direct, source: "", revision: 0)
        let bad = Edit(clips: [Clip(start: 2, end: 4, rate: 0)])
        XCTAssertThrowsError(try store.commit(Change(name: "Invalid", edit: bad), revision: 1))
        XCTAssertEqual(try store.load(), project)
        XCTAssertThrowsError(try store.commit(Change(takeID: UUID()), revision: 1))
        let shot = Focus(start: 0.5, end: 1.8, center: .middle, zoom: 2)
        XCTAssertThrowsError(try CameraSettings(manual: [shot, shot]).validate(duration: 4))
    }

    func testTraversalAndSymlinksAreRejected() throws {
        XCTAssertThrowsError(try store.checkedFile("../source.mov"))
        XCTAssertThrowsError(try store.checkedFile(source.path))
        try FileManager.default.createSymbolicLink(at: store.url.appendingPathComponent("outside"), withDestinationURL: source)
        XCTAssertThrowsError(try store.checkedFile("outside"))
    }

    func testUnknownVersionCannotBeOverwritten() throws {
        let file = store.url.appendingPathComponent("project.json")
        let bytes = Data(#"{"version":5}"#.utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try store.commit(Change(name: "Never"), revision: 0))
        XCTAssertThrowsError(try store.create(name: "Never"))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testRecordingMergesGesturesAndStoresNoTypedCharacters() throws {
        var recorder = Rehearsal()
        for time in [0.1, 0.3] {
            recorder.press(.middle, at: time, right: false)
            recorder.release(.middle, at: time + 0.06)
        }
        recorder.press(.middle, at: 1, right: false)
        recorder.release(NormalizedPoint(x: 0.9, y: 0.9), at: 1.5)
        recorder.scroll(.middle, delta: 10, at: 2)
        recorder.scroll(.middle, delta: 40, at: 2.1)
        recorder.typing(at: 3, key: nil)
        recorder.typing(at: 3.2, key: nil)
        recorder.typing(at: 4, key: "return")
        var script = recorder.events
        XCTAssertEqual(script.map(\.kind), [.doubleClick, .drag, .scroll, .text, .key])
        XCTAssertEqual(script[2].delta, 50)
        XCTAssertNil(script[3].text)
        XCTAssertThrowsError(try Scenario.validate(script, forReplay: true))
        script[3].text = "Demo"
        try Scenario.validate(script, forReplay: true)
    }

    func testInvalidScriptsAndTiming() throws {
        XCTAssertThrowsError(try Scenario.validate([Step(at: 0, kind: .click)]))
        XCTAssertThrowsError(try Scenario.validate([Step(at: 0, kind: .move, point: NormalizedPoint(x: -0.1, y: 0.2))]))
        XCTAssertThrowsError(try Scenario.validate([Step(at: 1, kind: .key, key: "unknown")]))
        XCTAssertThrowsError(try Scenario.validate([Step(at: 0, kind: .wait, duration: 2), click], forReplay: true))
        let moved = Scenario.move([click, Step(at: 2, kind: .wait, duration: 1.5)], from: 1, to: 0)
        XCTAssertEqual(moved.map(\.at), [1, 2.5])
        XCTAssertEqual(moved.last?.kind, .click)
    }

    func testSecondaryDisplayCoordinateRoundTrip() throws {
        let bounds = CGRect(x: -1536, y: -300, width: 1536, height: 1000)
        let position = CGPoint(x: -1200, y: -200)
        let source = try XCTUnwrap(CoordinateConverter.normalized(position, in: bounds))
        XCTAssertEqual(source.y, 0.9, accuracy: 1e-8)
        let result = CoordinateConverter.screen(source, in: bounds)
        XCTAssertEqual(result.x, position.x, accuracy: 1e-8)
        XCTAssertEqual(result.y, position.y, accuracy: 1e-8)
    }
}
