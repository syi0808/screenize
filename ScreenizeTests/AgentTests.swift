import XCTest

final class AgentTests: XCTestCase {
    func testSchemaRejectsUnknownKeysAndInvalidTypes() {
        let tool = Tool.projectEdit
        XCTAssertThrowsError(try tool.validate(["project": "/x", "revision": true, "change": [:]]))
        XCTAssertThrowsError(try tool.validate(["project": "/x", "revision": 1, "change": ["typo": false]]))
        XCTAssertThrowsError(try Tool.captureStart.validate(["sourceID": "window:1", "mode": "replay", "revision": 0, "project": "/x"]))
        XCTAssertThrowsError(try Tool.scenarioReplay.validate(["sourceID": "window:1", "revision": 0, "project": "/x"]))
    }

    @MainActor
    func testMCPAndJSONLinesUseSameRevision() async throws {
        let pipe = Stdio()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".screenize")
        defer { try? FileManager.default.removeItem(at: url) }
        let created = await pipe.command(["id": 1, "tool": "project_create", "arguments": ["project": url.path]])
        XCTAssertNil(created["error"])
        let args: Object = ["project": url.path, "revision": 0, "change": ["name": "New name"]]
        let request: Object = ["id": 2, "jsonrpc": "2.0", "method": "tools/call",
                               "params": ["name": "project_edit", "arguments": args]]
        let updated = await pipe.rpc(request)
        XCTAssertEqual((updated?["result"] as? Object)?["isError"] as? Bool, false)
        let stale = await pipe.command(["id": 3, "tool": "project_edit", "arguments": args])
        XCTAssertEqual((stale["error"] as? Object)?["code"] as? String, "revision_conflict")
        XCTAssertEqual(try ProjectStore(url).load().name, "New name")
        let notification = await pipe.rpc(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(notification)
    }

    @MainActor
    func testReplayRequiresMatchingTargetBeforeInput() {
        let source = CaptureSource(id: "window:10", name: "Test", frame: .zero, window: 10, process: 40, bundle: "test.app")
        XCTAssertThrowsError(try Replay(source: source, expectedBundle: "different.app", steps: [Step(at: 0, kind: .wait)])) { error in
            XCTAssertEqual((error as? StudioError)?.code, "wrong_target")
        }
    }
}
