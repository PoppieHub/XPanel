import Foundation

final class MCPBridge {
    private enum Phase { case starting, initializing, ready }

    /// JSON-RPC id — строка или число; держим Sendable-копию, чтобы отвечать из фоновой задачи
    private enum RequestID: Sendable {
        case string(String), integer(Int64), real(Double)

        init?(_ raw: Any) {
            if let s = raw as? String {
                self = .string(s)
            } else if let n = raw as? NSNumber, !MCPTool.isBoolean(n) {
                self = CFNumberIsFloatType(n) ? .real(n.doubleValue) : .integer(n.int64Value)
            } else {
                return nil
            }
        }

        var json: Any {
            switch self {
            case .string(let s): s
            case .integer(let n): n
            case .real(let n): n
            }
        }
    }
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let instructions = """
        Use list_servers to identify the server. Prefer its ID when names are ambiguous.
        If a server response includes next, ask the user to complete that step in XPanel.
        Enter credentials and verify SSH host keys in XPanel. The user confirms client deletion and stopping Xray in XPanel.
        """

    private let path: String
    private static let output = DispatchQueue(label: "xpanel.mcp.stdout")
    private let inFlight = DispatchGroup()
    private var phase = Phase.starting

    private init(path: String) { self.path = path }

    /// Клиент закрыл stdin: ответы на уже начатые вызовы всё равно отдаём
    static func run(path: String) {
        let bridge = MCPBridge(path: path)
        while let line = readLine() {
            bridge.receive(Data(line.utf8))
        }
        bridge.inFlight.wait()
    }

    private func receive(_ line: Data) {
        let input: Any
        do {
            input = try JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed)
        } catch {
            fail(nil, -32700, "Parse error")
            return
        }
        guard let request = input as? [String: Any], request["jsonrpc"] as? String == "2.0",
            let method = request["method"] as? String
        else {
            fail(nil, -32600, "Invalid request")
            return
        }
        guard let rawID = request["id"] else {
            if method == "notifications/initialized", phase == .initializing { phase = .ready }
            return
        }
        guard let id = RequestID(rawID) else {
            fail(nil, -32600, "Invalid request ID")
            return
        }
        let rawParams = request["params"] ?? [String: Any]()
        guard let params = rawParams as? [String: Any] else {
            fail(id, -32602, "Expected a params object")
            return
        }
        switch method {
        case "initialize":
            guard phase == .starting, let version = params["protocolVersion"] as? String else {
                fail(id, -32602, "Expected initial protocolVersion")
                return
            }
            phase = .initializing
            reply(
                id,
                [
                    "protocolVersion": Self.versions.contains(version) ? version : Self.versions[0],
                    "capabilities": ["tools": ["listChanged": false]],
                    "instructions": Self.instructions,
                    "serverInfo": [
                        "name": "xpanel",
                        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0",
                    ],
                ])
        case "ping": reply(id, [:])
        case _ where phase != .ready: fail(id, -32000, "Server is not initialized")
        case "tools/list": reply(id, ["tools": MCPTool.all.map(\.definition)])
        case "tools/call": call(id, params)
        default: fail(id, -32601, "Method not found")
        }
    }

    private func call(_ id: RequestID, _ params: [String: Any]) {
        guard let name = params["name"] as? String, let tool = MCPTool.all.first(where: { $0.name == name }) else {
            fail(id, -32602, "Unknown XPanel tool")
            return
        }
        let rawArguments = params["arguments"] ?? [String: Any]()
        guard let arguments = rawArguments as? [String: Any] else {
            fail(id, -32602, "Expected an arguments object")
            return
        }
        if let error = tool.argumentError(arguments) {
            reply(id, Self.toolResult(error, isError: true))
            return
        }
        let request: Data
        do {
            request = try JSONSerialization.data(withJSONObject: ["id": 1, "method": name, "params": arguments])
        } catch {
            fail(id, -32602, "Expected JSON arguments")
            return
        }
        let path = path, inFlight = inFlight
        inFlight.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { inFlight.leave() }
            do {
                let response = try ControlSocket.request(path: path, data: request)
                guard let body = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
                    let responseID = body["id"] as? NSNumber, !MCPTool.isBoolean(responseID), responseID == 1
                else { throw ControlSocket.Failure(errorDescription: "Invalid XPanel control response") }
                if let error = body["error"] as? [String: Any], let code = error["code"] as? String,
                    let message = error["message"] as? String,
                    body["result"] == nil
                {
                    Self.reply(id, Self.toolResult("\(code): \(message)", isError: true))
                } else if let result = body["result"], body["error"] == nil {
                    let json = try JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed, .withoutEscapingSlashes])
                    Self.reply(id, Self.toolResult(String(decoding: json, as: UTF8.self)))
                } else {
                    throw ControlSocket.Failure(errorDescription: "Invalid XPanel control response")
                }
            } catch {
                Self.reply(id, Self.toolResult(error.localizedDescription, isError: true))
            }
        }
    }

    private static func toolResult(_ text: String, isError: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    private static func reply(_ id: RequestID, _ result: [String: Any]) {
        emit(["jsonrpc": "2.0", "id": id.json, "result": result])
    }

    private func reply(_ id: RequestID, _ result: [String: Any]) { Self.reply(id, result) }

    private func fail(_ id: RequestID?, _ code: Int, _ message: String) {
        Self.emit(["jsonrpc": "2.0", "id": id?.json ?? NSNull(), "error": ["code": code, "message": message]])
    }

    private static func emit(_ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        output.sync { try? FileHandle.standardOutput.write(contentsOf: data + [0x0A]) }
    }
}
