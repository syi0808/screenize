import Foundation

@MainActor
final class Stdio {
    private let service = CommandService()
    private static let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    func run(_ args: [String]) async -> Int32 {
        guard let mode = args.first else { return 2 }
        if mode == "--call" {
            guard args.count == 3 else {
                printLine(["error": "Usage: Screenize --call TOOL '{...}'"])
                return 2
            }
            do {
                let arguments = try parse(args[2])
                let result = try await service.run(args[1], arguments, persistent: false)
                printLine(["result": result])
                return 0
            } catch {
                printLine(["error": Self.failure(error)])
                return 1
            }
        }
        if mode == "--help" || mode == "--tools" {
            printLine(["modes": ["--call TOOL JSON", "--agent", "--mcp"], "tools": Tool.allCases.map(\.descriptor)])
            return 0
        }
        guard mode == "--mcp" || mode == "--agent" else { return 2 }
        while let line = await Task.detached(priority: .userInitiated, operation: { readLine() }).value {
            if line.isEmpty { continue }
            do {
                let request = try parse(line)
                if mode == "--mcp" {
                    if let reply = await rpc(request) { printLine(reply) }
                } else {
                    printLine(await command(request))
                }
            } catch {
                if mode == "--mcp" {
                    printLine(rpcError(id: NSNull(), code: -32700, message: "Parse error"))
                } else {
                    printLine(["error": Self.failure(error)])
                }
            }
        }
        await service.shutdown()
        return 0
    }

    private func parse(_ text: String) throws -> Object {
        guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object else {
            throw StudioError("Expected a JSON object.")
        }
        return object
    }

    private func printLine(_ object: Object) {
        let line = (try? Wire.string(object)) ?? #"{"error":{"code":"encoding_failed"}}"#
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func failure(_ error: Error) -> Object {
        let fallback = error is CancellationError ? "cancelled" : "operation_failed"
        return ["code": (error as? StudioError)?.code ?? fallback, "message": error.localizedDescription]
    }

    func command(_ request: Object) async -> Object {
        let id = request["id"] ?? NSNull()
        do {
            guard let name = request["tool"] as? String else { throw StudioError("Missing tool.") }
            guard let args = (request["arguments"] ?? Object()) as? Object else { throw StudioError("Invalid arguments.") }
            return ["id": id, "result": try await service.run(name, args)]
        } catch {
            return ["id": id, "error": Self.failure(error)]
        }
    }

    private func rpcError(id: Any, code: Int, message: String) -> Object {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    func rpc(_ request: Object) async -> Object? {
        guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
            return rpcError(id: request["id"] ?? NSNull(), code: -32600, message: "Invalid Request")
        }
        guard let id = request["id"] else { return nil }
        let params = request["params"] as? Object ?? [:]
        let result: Object
        switch method {
        case "initialize":
            let version = params["protocolVersion"] as? String ?? ""
            result = ["protocolVersion": Self.supported.contains(version) ? version : Self.supported[0],
                      "capabilities": ["tools": Object()], "serverInfo": ["name": "screenize", "version": "1.0.0"]]
        case "ping": result = [:]
        case "tools/list": result = ["tools": Tool.allCases.map(\.descriptor)]
        case "tools/call":
            guard let name = params["name"] as? String, Tool(rawValue: name) != nil,
                  let arguments = (params["arguments"] ?? Object()) as? Object else {
                return rpcError(id: id, code: -32602, message: "Invalid tool or arguments")
            }
            do {
                let output = try await service.run(name, arguments)
                result = ["content": [["type": "text", "text": try Wire.string(output)]], "isError": false]
            } catch {
                let text = (try? Wire.string(Self.failure(error))) ?? error.localizedDescription
                result = ["content": [["type": "text", "text": text]], "isError": true]
            }
        default: return rpcError(id: id, code: -32601, message: "Method not found")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }
}
