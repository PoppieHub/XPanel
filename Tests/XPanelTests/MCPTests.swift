import Darwin
import Foundation

@testable import XPanelCore

@MainActor
func mcpTests() async {
    suite("MCP")
    let names = [
        "list_servers", "add_server", "connect_server", "disconnect_server", "server_status", "list_inbounds", "list_clients",
        "list_tariffs", "issue_access", "renew_client", "set_client_enabled", "delete_client", "restart_xray", "stop_xray",
        "scanner_status", "scanner_install", "scanner_set", "scanner_uninstall",
    ]
    await test("MCP: инструмент на каждый метод управления, без лишних") {
        checkEqual(MCPTool.all.map(\.method), ControlMethod.allCases)
    }
    await test("MCP: схемы 18 инструментов и проверка аргументов") {
        let tools = Dictionary(uniqueKeysWithValues: MCPTool.all.map { ($0.name, $0) })
        checkEqual(Set(tools.keys), Set(names))
        check(tools["set_client_enabled"]?.argumentError(["server": "Test", "email": "alice", "enabled": 1]) != nil)
        check(tools["set_client_enabled"]?.argumentError(["server": "Test", "email": "alice", "enabled": false]) == nil)
        check(tools["issue_access"]?.argumentError(["server": "Test", "tariff": "Basic", "people": []]) != nil)
        check(tools["issue_access"]?.argumentError(["server": "Test", "tariff": "Basic", "people": ["Alice", "Bob"]]) == nil)
        check(tools["add_server"]?.argumentError(["name": "Test", "host": "localhost", "password": "secret"]) != nil)
        check(tools["renew_client"]?.argumentError(["server": "Test", "email": "alice", "tariff": "Basic", "days": 1]) != nil)
        check(tools["renew_client"]?.argumentError(["server": "Test", "email": "alice", "days": 1.5]) != nil)
        check(tools["renew_client"]?.argumentError(["server": "Test", "email": "alice", "add_gb": 1.5]) == nil)
        check(tools["renew_client"]?.argumentError(["server": "Test", "email": "alice", "days": 36_501]) != nil, "срок до 100 лет")
        check(tools["add_server"]?.argumentError(["name": "a", "host": "h", "ssh_port": 0]) != nil, "порт 0 — ошибка")
    }
    guard let executable = ProcessInfo.processInfo.environment["XPANEL_APP_BINARY"] else {
        skip("MCP через stdio", "не задан XPANEL_APP_BINARY")
        return
    }
    await test("MCP через stdio: согласование, список, вызов и ошибки сокета") {
        let path = "/tmp/xpanel-mcp-\(UUID().uuidString.prefix(8)).sock"
        let socket = ControlSocket(path: path) { request in
            let message = JSON.parse(request) ?? .null
            let id = message["id"].any
            switch message["method"].str {
            case "list_servers": return jsonData(["id": id, "result": [["name": "Амстердам"]]])
            case "delete_client":
                try? await Task.sleep(for: .milliseconds(400))
                return jsonData(["id": id, "error": ["code": "declined", "message": "User declined"]])
            case "list_clients":
                return jsonData(["id": id, "result": [message["params"]["server"].str, String(repeating: "a", count: 70_000)]])
            default: return jsonData(["id": "wrong", "result": true])
            }
        }
        try socket.start()
        let client: MCPTestClient
        do { client = try MCPTestClient(executable: executable, path: path) } catch {
            socket.stop()
            throw error
        }
        defer {
            client.stop()
            socket.stop()
        }

        try client.send(#"{"jsonrpc":"2.0","id":"init","method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        let initial = try client.receive()
        checkEqual(initial["id"].str, "init")
        checkEqual(initial["result"]["protocolVersion"].str, "2025-06-18")
        check(initial["result"]["instructions"].str.contains("list_servers"))
        try client.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        try client.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try client.receive()["result"]["tools"].array
        checkEqual(Set(tools.map { $0["name"].str }), Set(names))
        checkEqual(
            tools.first(where: { $0["name"].str == "set_client_enabled" })?["inputSchema"]["properties"]["enabled"]["type"].str,
            "boolean")

        try client.send(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_servers"}}"#)
        let servers = try client.receive()["result"]
        checkEqual(JSON.parse(Data(servers["content"][0]["text"].str.utf8))?[0]["name"].str, "Амстердам")

        try client.send(
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_clients","arguments":{"server":"Амстердам"}}}"#)
        let clients = try client.receive()["result"]["content"][0]["text"].str
        checkEqual(JSON.parse(Data(clients.utf8))?[0].str, "Амстердам")
        checkEqual(JSON.parse(Data(clients.utf8))?[1].str.count, 70_000)

        try client.send(
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"delete_client","arguments":{"server":"Test","email":"alice"}}}"#
        )
        try client.send(#"{"jsonrpc":"2.0","id":5,"method":"ping"}"#)
        checkEqual(try client.receive()["id"].int, 5)
        let declined = try client.receive()
        checkEqual(declined["id"].int, 4)
        check(declined["result"]["isError"].bool)
        checkEqual(declined["result"]["content"][0]["text"].str, "declined: User declined")

        try client.send(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"server_status","arguments":{"server":"Test"}}}"#)
        checkEqual(try client.receive()["result"]["content"][0]["text"].str, "Invalid XPanel control response")
        try client.send(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"server_status"}}"#)
        checkEqual(try client.receive()["result"]["content"][0]["text"].str, "Missing required argument: server")

        try client.send(
            #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"delete_client","arguments":{"server":"Test","email":"bob"}}}"#
        )
        client.closeInput()
        checkEqual(try client.receive()["id"].int, 9, "stdin закрыт, но начатый вызов получает ответ")
    }
    await test("MCP: недоступный XPanel — понятная ошибка инструмента") {
        let path = "/tmp/xpanel-mcp-\(UUID().uuidString.prefix(8)).sock"
        let client = try MCPTestClient(executable: executable, path: path)
        defer { client.stop() }
        try client.send(#"{"jsonrpc":"2.0","id":"init","method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
        _ = try client.receive()
        try client.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        try client.send(#"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"list_servers"}}"#)
        let unavailable = try client.receive()["result"]
        check(unavailable["isError"].bool)
        check(unavailable["content"][0]["text"].str.contains("enable AI Control"))
    }
}

private final class MCPTestClient {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffered = Data()

    init(executable: String, path: String) throws {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--mcp"]
        process.standardInput = input
        process.standardOutput = output
        var environment = ProcessInfo.processInfo.environment
        environment["XPANEL_CONTROL_SOCKET"] = path
        process.environment = environment
        try process.run()
    }

    func closeInput() { try? input.fileHandleForWriting.close() }

    func send(_ line: String) throws { try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) }

    func receive() throws -> JSON {
        let fd = output.fileHandleForReading.fileDescriptor
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let end = buffered.firstIndex(of: 0x0A) {
                let line = buffered.prefix(upTo: end)
                buffered.removeSubrange(...end)
                if let response = JSON.parse(line) { return response }
                throw ControlSocket.Failure(errorDescription: "Invalid JSON on MCP stdout")
            }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&descriptor, 1, 100) <= 0 { continue }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffered.append(chunk)
        }
        throw ControlSocket.Failure(errorDescription: "Expected an MCP response on stdout")
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}
