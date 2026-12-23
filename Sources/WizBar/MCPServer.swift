import Foundation
import Network

private enum MCPToolError: Error, LocalizedError {
    case invalidParams(String)
    case noLight(String)
    case failure(String)

    var errorDescription: String? {
        switch self {
        case .invalidParams(let text), .noLight(let text), .failure(let text): return text
        }
    }
}

struct MCPTool {
    let name: String
    let description: String
    let inputSchema: [String: Any]
}

struct MCPHTTPRequest {
    let method: String
    let path: String
    let body: Data
}

private enum MCPReadError: Error {
    case incomplete
    case tooLarge
}

@MainActor final class MCPServer: ObservableObject {
    static let defaultPort: UInt16 = 8888
    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var port: UInt16

    let lights: Lights
    private let defaults: UserDefaults
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    init(lights: Lights, defaults: UserDefaults = .standard) {
        self.lights = lights
        self.defaults = defaults
        let saved = defaults.integer(forKey: "mcpPort")
        self.port = saved > 0 && saved <= 65535 ? UInt16(saved) : Self.defaultPort
    }

    func start() {
        guard listener == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { status = "Invalid MCP port."; return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let nwListener = try? NWListener(using: parameters, on: nwPort) else {
            status = "Could not start MCP server on port \(port)."
            return
        }
        nwListener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.running = true
                    self.status = "MCP: http://127.0.0.1:\(self.port)/mcp"
                case .failed(let error):
                    self.running = false
                    self.status = "MCP server failed: \(error.localizedDescription)"
                    self.listener = nil
                case .cancelled:
                    self.running = false
                    self.status = ""
                    self.listener = nil
                default: break
                }
            }
        }
        nwListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        nwListener.start(queue: .global(qos: .utility))
        listener = nwListener
    }

    func stop() {
        listener?.cancel()
        listener = nil
        running = false
        status = ""
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    func setPort(_ value: String) {
        guard let parsed = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(parsed), UInt16(parsed) != port else {
            status = "Enter a port between 1 and 65535."
            return
        }
        let wasRunning = running
        stop()
        port = UInt16(parsed)
        defaults.set(parsed, forKey: "mcpPort")
        if wasRunning { start() }
    }

    private func accept(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                Task { @MainActor in self?.connections.removeValue(forKey: ObjectIdentifier(connection)) }
            default: break
            }
        }
        connection.start(queue: .global(qos: .utility))
        readRequest(connection) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                Task { @MainActor in self.finish(connection) }
            case .success(let request):
                Task { @MainActor in
                    let response = await self.handleHTTP(request)
                    self.write(response, to: connection)
                }
            }
        }
    }

    private func finish(_ connection: NWConnection) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
    }

    private func write(_ response: (status: String, contentType: String?, body: Data), to connection: NWConnection) {
        var header = "HTTP/1.1 \(response.status)\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Access-Control-Allow-Headers: Content-Type, Accept, MCP-Protocol-Version\r\n"
        header += "Access-Control-Allow-Methods: POST, GET, DELETE, OPTIONS\r\n"
        if let contentType = response.contentType { header += "Content-Type: \(contentType)\r\n" }
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        let data = Data(header.utf8) + response.body
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.finish(connection) }
        })
    }

    nonisolated private func readRequest(_ connection: NWConnection, buffer: Data = Data(),
                                         completion: @escaping (Result<MCPHTTPRequest, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let error { completion(.failure(error)); return }
            var buffer = buffer
            if let content { buffer.append(content) }
            if let headerEnd = MCPServer.findHeaderEnd(buffer) {
                let headers = String(decoding: buffer.prefix(headerEnd - 4), as: UTF8.self)
                let lines = headers.split(separator: "\r\n")
                let requestLine = lines.first.map { $0.split(separator: " ") } ?? []
                let method = requestLine.count > 0 ? String(requestLine[0]) : "GET"
                let path = requestLine.count > 1 ? String(requestLine[1]) : "/"
                let length = lines
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                if buffer.count >= headerEnd + length {
                    let body = Data(buffer[headerEnd..<(headerEnd + length)])
                    completion(.success(MCPHTTPRequest(method: method, path: path, body: body)))
                    return
                }
            }
            if isComplete { completion(.failure(MCPReadError.incomplete)); return }
            if buffer.count > 1_000_000 { completion(.failure(MCPReadError.tooLarge)); return }
            self.readRequest(connection, buffer: buffer, completion: completion)
        }
    }

    nonisolated static func findHeaderEnd(_ data: Data) -> Int? {
        let separator = Array("\r\n\r\n".utf8)
        let bytes = [UInt8](data)
        guard bytes.count >= separator.count else { return nil }
        for index in 0...(bytes.count - separator.count) {
            if Array(bytes[index..<(index + separator.count)]) == separator { return index + separator.count }
        }
        return nil
    }

    func handleHTTP(_ request: MCPHTTPRequest) async -> (status: String, contentType: String?, body: Data) {
        let jsonType = "application/json; charset=utf-8"
        guard request.path == "/mcp" || request.path == "/" else {
            return ("404 Not Found", jsonType, jsonData(["error": "Not found"]))
        }
        switch request.method {
        case "OPTIONS":
            return ("204 No Content", nil, Data())
        case "DELETE":
            return ("202 Accepted", nil, Data())
        case "GET":
            return ("405 Method Not Allowed", jsonType, jsonData(["error": "Use POST for MCP JSON-RPC requests"]))
        case "POST":
            let result = await handleJSONRPC(request.body)
            if result.isEmpty { return ("202 Accepted", nil, Data()) }
            return ("200 OK", jsonType, result)
        default:
            return ("405 Method Not Allowed", jsonType, jsonData(["error": "Method not allowed"]))
        }
    }

    func handleJSONRPC(_ body: Data) async -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return errorResponse(id: nil, code: -32700, message: "Parse error")
        }
        let id = object["id"]
        let isNotification = id == nil
        guard object["jsonrpc"] as? String == "2.0", let method = object["method"] as? String else {
            return isNotification ? Data() : errorResponse(id: id, code: -32600, message: "Invalid Request")
        }
        let params = object["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            result = [
                "protocolVersion": "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "lightbar", "version": "0.1.0"]
            ]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": Self.tools.map { Self.toolDescriptor($0) }]
        case "tools/call":
            guard let name = params["name"] as? String else {
                return isNotification ? Data() : errorResponse(id: id, code: -32602, message: "Missing tool name")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            result = await callTool(name: name, arguments: arguments)
        default:
            return isNotification ? Data() : errorResponse(id: id, code: -32601, message: "Method not found")
        }
        return isNotification ? Data() : jsonData(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result])
    }

    private func errorResponse(id: Any?, code: Int, message: String) -> Data {
        jsonData(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]])
    }

    private func jsonData(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }

    private func jsonText(_ value: Any) -> String {
        String(decoding: jsonData(value), as: UTF8.self)
    }

    static let tools: [MCPTool] = {
        let select: [String: Any] = [
            "ip": ["type": "string", "description": "Bulb IPv4 address."],
            "name": ["type": "string", "description": "Bulb name (case-insensitive substring)."]
        ]
        let all: [String: Any] = ["type": "boolean", "description": "Apply to all known lights."]
        func schema(_ extra: [String: Any] = [:], required: [String] = [], includeSelect: Bool = true) -> [String: Any] {
            var properties = includeSelect ? select : [:]
            for (key, value) in extra { properties[key] = value }
            return ["type": "object", "properties": properties, "required": required]
        }
        return [
            MCPTool(name: "list_lights", description: "List all known WiZ lights with their current state.",
                    inputSchema: schema([:], includeSelect: false)),
            MCPTool(name: "discover_lights", description: "Broadcast-discover WiZ lights on the local network, then list them.",
                    inputSchema: schema([:], includeSelect: false)),
            MCPTool(name: "get_light", description: "Refresh and return the state of one light.",
                    inputSchema: schema()),
            MCPTool(name: "set_power", description: "Turn one light or all lights on or off.",
                    inputSchema: schema(["state": ["type": "boolean", "description": "True for on, false for off."], "all": all], required: ["state"])),
            MCPTool(name: "set_brightness", description: "Set brightness percentage (1-100) of one light or all lights.",
                    inputSchema: schema(["brightness": ["type": "integer", "minimum": 1, "maximum": 100], "all": all], required: ["brightness"])),
            MCPTool(name: "set_temperature", description: "Set white temperature in Kelvin (2200-6500) of one light or all lights.",
                    inputSchema: schema(["temperature": ["type": "integer", "minimum": 2200, "maximum": 6500], "all": all], required: ["temperature"])),
            MCPTool(name: "set_color", description: "Set RGB color (0-255 each) of one light or all lights.",
                    inputSchema: schema(["r": ["type": "integer", "minimum": 0, "maximum": 255],
                                         "g": ["type": "integer", "minimum": 0, "maximum": 255],
                                         "b": ["type": "integer", "minimum": 0, "maximum": 255],
                                         "dimming": ["type": "integer", "minimum": 1, "maximum": 100],
                                         "all": all], required: ["r", "g", "b"])),
            MCPTool(name: "set_scene", description: "Activate a WiZ preset scene by numeric sceneId (6 Cozy, 15 Focus, 14 Night, 3 Sunset, 5 Fireplace, 1 Ocean, 2 Romance, 7 Forest, 4 Party, 16 Relax, 18 TV, 29 Candle).",
                    inputSchema: schema(["scene_id": ["type": "integer", "description": "WiZ scene ID."], "all": all], required: ["scene_id"])),
            MCPTool(name: "add_light", description: "Add a WiZ light by IPv4 address.",
                    inputSchema: schema(["ip": ["type": "string", "description": "Bulb IPv4 address."]], required: ["ip"], includeSelect: false)),
            MCPTool(name: "remove_light", description: "Forget a known light.",
                    inputSchema: schema()),
            MCPTool(name: "rename_light", description: "Rename a known light.",
                    inputSchema: schema(["new_name": ["type": "string", "description": "New display name."]], required: ["new_name"]))
        ]
    }()

    static func toolDescriptor(_ tool: MCPTool) -> [String: Any] {
        ["name": tool.name, "description": tool.description, "inputSchema": tool.inputSchema]
    }

    private func callTool(name: String, arguments: [String: Any]) async -> [String: Any] {
        do {
            let text = try await runTool(name, arguments)
            return ["content": [["type": "text", "text": text]]]
        } catch {
            return ["content": [["type": "text", "text": "Error: \(error.localizedDescription)"]], "isError": true]
        }
    }

    private func intArg(_ args: [String: Any], _ key: String, min: Int, max: Int) throws -> Int {
        guard let raw = args[key], let value = (raw as? NSNumber)?.intValue, (min...max).contains(value) else {
            throw MCPToolError.invalidParams("\(key) must be an integer between \(min) and \(max).")
        }
        return value
    }

    private func resolveTarget(_ args: [String: Any]) -> String? {
        if let ip = args["ip"] as? String, !ip.isEmpty { return ip }
        if let name = args["name"] as? String, !name.isEmpty {
            return lights.bulbs.first { $0.name.localizedCaseInsensitiveContains(name) }?.ip
        }
        return lights.selected
    }

    private func bulbDict(_ bulb: Bulb) -> [String: Any] {
        var dict: [String: Any] = [
            "ip": bulb.ip, "name": bulb.name, "on": bulb.on,
            "brightness": bulb.brightness, "temperature": bulb.temperature,
            "online": bulb.online
        ]
        if let sceneID = bulb.sceneID { dict["sceneId"] = sceneID }
        return dict
    }

    private func runTool(_ name: String, _ args: [String: Any]) async throws -> String {
        switch name {
        case "list_lights":
            lights.refresh()
            return jsonText(lights.bulbs.map { bulbDict($0) })

        case "discover_lights":
            lights.discover()
            try? await Task.sleep(for: .seconds(2.5))
            return jsonText(lights.bulbs.map { bulbDict($0) })

        case "get_light":
            guard let ip = resolveTarget(args) else { throw MCPToolError.noLight("No light matched or selected.") }
            lights.send(ip, "getPilot")
            try? await Task.sleep(for: .milliseconds(250))
            guard let bulb = lights.bulbs.first(where: { $0.ip == ip }) else { throw MCPToolError.noLight("Unknown light \(ip).") }
            return jsonText(bulbDict(bulb))

        case "set_power":
            guard let state = args["state"] as? Bool else { throw MCPToolError.invalidParams("state must be a boolean.") }
            try applyControl(["state": state], args)
            return jsonText(["ok": true])

        case "set_brightness":
            let brightness = try intArg(args, "brightness", min: 1, max: 100)
            try applyControl(["state": true, "dimming": brightness], args)
            return jsonText(["ok": true])

        case "set_temperature":
            let temperature = try intArg(args, "temperature", min: 2200, max: 6500)
            try applyControl(["state": true, "temp": Int((Double(temperature) / 100).rounded()) * 100], args)
            return jsonText(["ok": true])

        case "set_color":
            let r = try intArg(args, "r", min: 0, max: 255)
            let g = try intArg(args, "g", min: 0, max: 255)
            let b = try intArg(args, "b", min: 0, max: 255)
            var params: [String: Any] = ["state": true, "r": r, "g": g, "b": b]
            if args["dimming"] != nil { params["dimming"] = try intArg(args, "dimming", min: 1, max: 100) }
            try applyControl(params, args)
            return jsonText(["ok": true])

        case "set_scene":
            let sceneID = try intArg(args, "scene_id", min: 0, max: 1000)
            try applyControl(["state": true, "sceneId": sceneID], args)
            return jsonText(["ok": true])

        case "add_light":
            guard let ip = args["ip"] as? String else { throw MCPToolError.invalidParams("ip is required.") }
            lights.add(ip)
            if let message = lights.message { throw MCPToolError.failure(message) }
            let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
            return jsonText(bulbDict(Bulb(ip: trimmed, name: lights.current?.name ?? "WiZ light")))

        case "remove_light":
            guard let ip = resolveTarget(args) else { throw MCPToolError.noLight("No light matched or selected.") }
            lights.selected = ip
            lights.remove()
            return jsonText(["removed": ip])

        case "rename_light":
            guard let newName = args["new_name"] as? String, !newName.isEmpty else {
                throw MCPToolError.invalidParams("new_name is required.")
            }
            guard let ip = resolveTarget(args) else { throw MCPToolError.noLight("No light matched or selected.") }
            lights.selected = ip
            lights.rename(newName)
            return jsonText(["ip": ip, "name": lights.current?.name ?? newName])

        default:
            throw MCPToolError.invalidParams("Unknown tool \(name).")
        }
    }

    private func applyControl(_ params: [String: Any], _ args: [String: Any]) throws {
        if args["all"] as? Bool == true {
            guard !lights.bulbs.isEmpty else { throw MCPToolError.noLight("No known lights.") }
            lights.control(params, all: true)
        } else {
            guard let ip = resolveTarget(args) else { throw MCPToolError.noLight("No light matched or selected.") }
            lights.control(params, ips: [ip])
        }
    }
}
