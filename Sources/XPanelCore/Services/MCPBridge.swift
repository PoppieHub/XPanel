import Foundation

/// Режим `XPanel --mcp`: MCP-сервер по stdio, пересылает вызовы инструментов в сокет управления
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
        guard let (method, rawID, params) = parse(line) else { return }
        guard let rawID else {
            if method == "notifications/initialized", phase == .initializing { phase = .ready }
            return
        }
        guard let id = RequestID(rawID) else { return fail(nil, .invalidRequest, "Invalid request ID") }
        guard let params else { return fail(id, .invalidParams, "Expected a params object") }
        switch method {
        case "initialize": initialize(id, params)
        case "ping": reply(id, [:])
        case _ where phase != .ready: fail(id, .notInitialized, "Server is not initialized")
        case "tools/list": reply(id, ["tools": MCPTool.all.map(\.definition)])
        case "tools/call": call(id, params)
        default: fail(id, .methodNotFound, "Method not found")
        }
    }

    /// Запрос JSON-RPC 2.0: метод, id (нет — уведомление) и params (nil — не объект). nil — ответ об ошибке уже отправлен.
    private func parse(_ line: Data) -> (method: String, id: Any?, params: [String: Any]?)? {
        guard let input = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed) else {
            fail(nil, .parse, "Parse error")
            return nil
        }
        guard let request = input as? [String: Any], request["jsonrpc"] as? String == "2.0",
            let method = request["method"] as? String
        else {
            fail(nil, .invalidRequest, "Invalid request")
            return nil
        }
        return (method, request["id"], (request["params"] ?? [String: Any]()) as? [String: Any])
    }

    private func initialize(_ id: RequestID, _ params: [String: Any]) {
        guard phase == .starting, let version = params["protocolVersion"] as? String else {
            return fail(id, .invalidParams, "Expected initial protocolVersion")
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
    }

    private func call(_ id: RequestID, _ params: [String: Any]) {
        guard let name = params["name"] as? String, let tool = MCPTool.all.first(where: { $0.name == name }) else {
            fail(id, .invalidParams, "Unknown XPanel tool")
            return
        }
        let rawArguments = params["arguments"] ?? [String: Any]()
        guard let arguments = rawArguments as? [String: Any] else {
            fail(id, .invalidParams, "Expected an arguments object")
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
            fail(id, .invalidParams, "Expected JSON arguments")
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

    /// Стандартные коды ошибок JSON-RPC; notInitialized — из диапазона, отведённого серверу
    private enum RPCError: Int {
        case parse = -32700
        case invalidRequest = -32600
        case methodNotFound = -32601
        case invalidParams = -32602
        case notInitialized = -32000
    }

    private func fail(_ id: RequestID?, _ code: RPCError, _ message: String) {
        Self.emit(["jsonrpc": "2.0", "id": id?.json ?? NSNull(), "error": ["code": code.rawValue, "message": message]])
    }

    private static func emit(_ body: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        output.sync { try? FileHandle.standardOutput.write(contentsOf: data + [0x0A]) }
    }
}
