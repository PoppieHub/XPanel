import CoreFoundation
import Foundation

/// Описание инструмента MCP: схема аргументов и их проверка до отправки в XPanel
struct MCPTool {
    let method: ControlMethod
    var name: String { method.rawValue }
    let description: String
    var required: [String] = ["server"]
    var optional: [String] = []
    var readOnly = false

    static let all = [
        Self(method: .listServers, description: "List configured servers and their connection state.", required: [], readOnly: true),
        Self(
            method: .addServer, description: "Add a server to XPanel. Enter any credentials in XPanel.", required: ["name", "host"],
            optional: ["user", "ssh_port", "key_path", "auth", "panel_port", "panel_path", "https"]),
        Self(method: .connectServer, description: "Connect to a configured server. Follow any next step in the result."),
        Self(method: .disconnectServer, description: "Disconnect a server."),
        Self(method: .serverStatus, description: "Read resource usage and Xray status for a connected server.", readOnly: true),
        Self(method: .listInbounds, description: "List inbounds on a connected server.", readOnly: true),
        Self(method: .listClients, description: "List clients on a connected server.", readOnly: true),
        Self(method: .listTariffs, description: "List access tariffs for a connected server.", readOnly: true),
        Self(method: .issueAccess, description: "Issue access using a tariff ID or name.", required: ["server", "tariff", "people"]),
        Self(
            method: .renewClient, description: "Renew a client using a tariff name or individual renewal options.",
            required: ["server", "email"], optional: ["tariff", "days", "add_gb", "unlimited", "reset_traffic"]),
        Self(method: .setClientEnabled, description: "Enable or disable a client.", required: ["server", "email", "enabled"]),
        Self(
            method: .deleteClient, description: "Delete a client after confirmation in the XPanel window.", required: ["server", "email"]),
        Self(method: .restartXray, description: "Restart Xray on a connected server."),
        Self(method: .stopXray, description: "Stop Xray after confirmation in the XPanel window."),
        Self(
            method: .scannerStatus,
            description: "Read the scanner agent state, its mode and recent scanner visits (RKN, government, internet scanners).",
            readOnly: true),
        Self(method: .scannerInstall, description: "Install or update the scanner agent on a connected server."),
        Self(
            method: .scannerSet, description: "Turn the scanner monitor on or off and choose what scanners see: record, protect or strict.",
            optional: ["enabled", "mode"]),
        Self(method: .scannerUninstall, description: "Remove the scanner agent after confirmation in the XPanel window."),
    ]

    var definition: [String: Any] {
        let properties = Dictionary(uniqueKeysWithValues: (required + optional).map { ($0, Self.property($0)) })
        return [
            "name": name, "description": description, "annotations": ["readOnlyHint": readOnly],
            "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false],
        ]
    }

    func argumentError(_ arguments: [String: Any]) -> String? {
        for key in required where arguments[key] == nil { return "Missing required argument: \(key)" }
        for (key, value) in arguments {
            guard required.contains(key) || optional.contains(key) else { return "Unknown argument: \(key)" }
            guard Self.accepts(value, for: key) else { return "Invalid value for argument: \(key)" }
        }
        if method == .renewClient, arguments["tariff"] != nil, arguments.keys.count > required.count + 1 {
            return "Use either a tariff or individual renewal options."
        }
        return nil
    }

    private static func property(_ key: String) -> [String: Any] {
        switch key {
        case "server": return ["type": "string", "description": "XPanel server ID or name."]
        case "auth": return ["type": "string", "enum": ["key", "password"]]
        case "mode": return ["type": "string", "enum": ["record", "protect", "strict"]]
        case "people": return ["type": "array", "minItems": 1, "items": ["type": "string"]]
        case "ssh_port", "panel_port": return ["type": "integer", "minimum": 1, "maximum": 65_535]
        case "days": return ["type": "integer", "minimum": 0, "maximum": Renewal.maxDays]
        case "add_gb": return ["type": "number", "minimum": 0, "maximum": Renewal.maxGB]
        case "https", "enabled", "unlimited", "reset_traffic": return ["type": "boolean"]
        default: return ["type": "string"]
        }
    }

    static func isBoolean(_ number: NSNumber) -> Bool { CFGetTypeID(number) == CFBooleanGetTypeID() }

    private static func accepts(_ value: Any, for key: String) -> Bool {
        let schema = property(key)
        switch schema["type"] as? String {
        case "boolean": return (value as? NSNumber).map(isBoolean) == true
        case "array": return (value as? [String]).map { !$0.isEmpty } == true
        case "integer", "number":
            guard let number = value as? NSNumber, !isBoolean(number) else { return false }
            let scalar = number.doubleValue
            if schema["type"] as? String == "integer", scalar.rounded() != scalar { return false }
            let min = (schema["minimum"] as? NSNumber)?.doubleValue ?? 0
            return scalar >= min && scalar <= (schema["maximum"] as? NSNumber)?.doubleValue ?? 0
        default:
            guard let string = value as? String else { return false }
            return (schema["enum"] as? [String]).map { $0.contains(string) } ?? true
        }
    }
}
