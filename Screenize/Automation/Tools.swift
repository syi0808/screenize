import Foundation

typealias Object = [String: Any]

enum Wire {
    static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
    }

    static func string(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        guard let json = String(data: data, encoding: .utf8) else { throw StudioError("Invalid UTF-8.") }
        return json
    }

    static func merge(_ patch: Object, into base: Object) -> Object {
        base.merging(patch) { old, new in
            if let nested = new as? Object, let existing = old as? Object { return merge(nested, into: existing) }
            return new
        }
    }
}

enum Tool: String, CaseIterable {
    case projectCreate = "project_create"
    case projectRead = "project_read"
    case projectEdit = "project_edit"
    case movieImport = "movie_import"
    case legacyImport = "legacy_import"
    case sourcesList = "sources_list"
    case captureStart = "capture_start"
    case captureStatus = "capture_status"
    case capturePause = "capture_pause"
    case captureStop = "capture_stop"
    case captureCancel = "capture_cancel"
    case captureRecord = "capture_record"
    case scenarioCheck = "scenario_check"
    case scenarioReplay = "scenario_replay"
    case cameraPlan = "camera_plan"
    case renderFrame = "render_frame"
    case renderExport = "render_export"

    var descriptor: Object {
        let text: Object = ["type": "string"]
        let number: Object = ["type": "number"]
        let integer: Object = ["type": "integer"]
        let flag: Object = ["type": "boolean"]
        let point = Self.schema(["x": number, "y": number], required: ["x", "y"])
        let step = Self.schema([
            "at": number, "kind": ["type": "string", "enum": Step.Kind.allCases.map(\.rawValue)],
            "duration": number, "point": point, "to": point, "delta": integer, "text": text, "label": text,
            "area": Self.schema(["low": point, "high": point], required: ["low", "high"]),
            "key": ["type": "string", "enum": Scenario.keyCodes.keys.sorted()]
        ], required: ["at", "kind"])
        let steps: Object = ["type": "array", "items": step]
        let shot = Self.schema(["start": number, "end": number, "zoom": number, "center": point],
                               required: ["start", "end", "zoom", "center"])
        let clip = Self.schema(["start": number, "end": number, "rate": number], required: ["start", "end", "rate"])
        let edit = Self.schema([
            "clips": ["type": "array", "items": clip],
            "camera": Self.schema(["automatic": flag, "strength": number, "hold": number, "manual": ["type": "array", "items": shot]]),
            "style": Self.schema(["inset": number, "corners": number, "clicks": flag, "muted": flag,
                                  "backdrop": ["type": "string", "enum": Backdrop.allCases.map(\.rawValue)]])
        ])
        let project: Object = ["project": ["type": "string", "description": "Absolute .screenize package path"]]
        var fields = project
        var required = ["project"]
        let description: String
        switch self {
        case .sourcesList, .captureStart, .captureRecord, .captureStatus, .capturePause, .captureStop,
             .captureCancel, .scenarioReplay:
            return captureDescriptor()
        case .projectCreate:
            description = "Create a new package, optionally with a script. Step times are seconds. Points use a lower-left origin in 0...1."
            fields["name"] = text
            fields["scenario"] = steps
        case .projectRead:
            description = "Read the project, script, takes, frozen interactions and current revision."
        case .projectEdit:
            description = "Patch the project atomically. Arrays replace. Clips use source seconds. Manual zoom uses edited seconds."
            fields["change"] = Self.schema(["name": text, "scenario": steps, "takeID": text, "edit": edit])
            required.append("change")
        case .movieImport, .legacyImport:
            description = self == .movieImport ? "Copy a local movie into a new take with optional source-time events."
                : "Import a copy of a v4/v5 package's movie, trim and click stream."
            fields["input"] = text
            if self == .movieImport { fields["events"] = steps }
            required.append("input")
        case .scenarioCheck:
            description = "Validate timing, targets and replacement text for replay without sending input or capturing."
        case .cameraPlan:
            description = "Inspect generated and manual shots, camera keys and optional samples at edited seconds."
            fields["times"] = ["type": "array", "items": number]
        case .renderFrame, .renderExport:
            description = self == .renderExport ? "Export the edit to a new MP4 or MOV." : "Render an edited frame to a new PNG."
            fields["output"] = text
            required.append("output")
            if self == .renderFrame {
                fields["time"] = number
                required.append("time")
            }
        }
        if [.projectEdit, .movieImport, .legacyImport].contains(self) {
            fields["revision"] = integer
            required.append("revision")
        }
        return ["name": rawValue, "description": description, "inputSchema": Self.schema(fields, required: required)]
    }

    private func captureDescriptor() -> Object {
        var fields: Object = [:]
        var required: [String] = []
        let description: String
        switch self {
        case .sourcesList: description = "List available displays and windows. Requires Screen Recording access."
        case .captureStatus: description = "Read the current capture state in this session."
        case .capturePause:
            description = "Pause or resume recording and telemetry in this session."
            fields["paused"] = ["type": "boolean"]
            required = ["paused"]
        case .captureStop: description = "Finish this session's recording and append the take."
        case .captureCancel: description = "Discard the unfinished recording in this session."
        default:
            fields = [
                "project": ["type": "string"], "revision": ["type": "integer"], "sourceID": ["type": "string"],
                "systemAudio": ["type": "boolean"], "microphone": ["type": "boolean"], "fps": ["type": "integer", "enum": [30, 60]]
            ]
            required = ["project", "revision", "sourceID"]
            if self == .scenarioReplay {
                description = "Send live input to the matching window and record a take. Escape interrupts. Requires Accessibility."
                fields["expectedBundle"] = ["type": "string"]
                required.append("expectedBundle")
            } else {
                fields["mode"] = ["type": "string", "enum": ["direct", "rehearsal"]]
                required.append("mode")
                description = self == .captureRecord ? "Record for a fixed duration and append a take."
                    : "Start a recording in this persistent session. Rehearsal replaces the script when saved."
                if self == .captureRecord {
                    fields["seconds"] = ["type": "number", "minimum": 0.1, "maximum": 3600]
                    required.append("seconds")
                }
            }
        }
        return ["name": rawValue, "description": description, "inputSchema": Self.schema(fields, required: required)]
    }

    private static func schema(_ fields: Object, required: [String] = []) -> Object {
        ["type": "object", "properties": fields, "required": required, "additionalProperties": false]
    }

    func validate(_ arguments: Object) throws {
        guard let schema = descriptor["inputSchema"] as? Object else { throw StudioError("Missing schema.") }
        try Self.check(arguments, schema: schema, path: rawValue)
    }

    private static func check(_ value: Any, schema: Object, path: String) throws {
        let invalid = StudioError("Invalid value for \(path).")
        if let choices = schema["enum"] as? NSArray, !choices.contains(value) { throw invalid }
        switch schema["type"] as? String {
        case "object":
            guard let object = value as? Object, let properties = schema["properties"] as? Object else { throw invalid }
            for name in schema["required"] as? [String] ?? [] where object[name] == nil {
                throw StudioError("Missing \(path).\(name).")
            }
            for (key, item) in object {
                guard let field = properties[key] as? Object else { throw StudioError("Unknown field \(path).\(key).") }
                try check(item, schema: field, path: "\(path).\(key)")
            }
        case "array":
            guard let array = value as? [Any], let items = schema["items"] as? Object else { throw invalid }
            for (index, item) in array.enumerated() { try check(item, schema: items, path: "\(path)[\(index)]") }
        case "string": guard value is String else { throw invalid }
        case "boolean": guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw invalid }
        case "number", "integer":
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { throw invalid }
            if schema["type"] as? String == "integer" && value as? Int == nil { throw invalid }
            if let low = schema["minimum"] as? Double, n.doubleValue < low { throw invalid }
            if let high = schema["maximum"] as? Double, n.doubleValue > high { throw invalid }
        default: throw invalid
        }
    }
}
