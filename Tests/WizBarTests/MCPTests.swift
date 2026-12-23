import XCTest
@testable import WizBar

@MainActor final class MCPTests: XCTestCase {
    private func makeServer() -> MCPServer {
        MCPServer(lights: Lights(preview: true), defaults: UserDefaults(suiteName: "MCPTests-\(UUID().uuidString)")!)
    }

    private func rpc(_ server: MCPServer, _ body: String) async -> [String: Any] {
        let data = await server.handleJSONRPC(Data(body.utf8))
        return try! XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testInitializeReturnsProtocolCapabilities() async {
        let server = makeServer()
        let response = await rpc(server, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        XCTAssertEqual(response["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(response["id"] as? Int, 1)
        let result = try! XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil(result["capabilities"])
        XCTAssertNotNil(result["serverInfo"])
    }

    func testToolsListExposesLightControls() async {
        let server = makeServer()
        let response = await rpc(server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let result = try! XCTUnwrap(response["result"] as? [String: Any])
        let tools = try! XCTUnwrap(result["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.isSuperset(of: ["list_lights", "set_power", "set_brightness", "set_temperature", "set_color", "set_scene"]))
        XCTAssertTrue(tools.allSatisfy { $0["inputSchema"] is [String: Any] })
    }

    func testNotificationGetsEmptyBody() async {
        let server = makeServer()
        let data = await server.handleJSONRPC(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        XCTAssertTrue(data.isEmpty)
    }

    func testParseErrorAndUnknownMethod() async {
        let server = makeServer()
        let parseError = await rpc(server, "not json")
        let error = try! XCTUnwrap(parseError["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, -32700)
        let unknown = await rpc(server, #"{"jsonrpc":"2.0","id":3,"method":"does/not/exist"}"#)
        let unknownError = try! XCTUnwrap(unknown["error"] as? [String: Any])
        XCTAssertEqual(unknownError["code"] as? Int, -32601)
    }

    func testToolCallReportsInvalidParamsAsToolError() async {
        let server = makeServer()
        let response = await rpc(server, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"set_brightness","arguments":{}}}"#)
        let result = try! XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
        let content = try! XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertTrue(try! XCTUnwrap(content.first?["text"] as? String).contains("brightness"))
    }

    func testListLightsReturnsKnownBulbs() async {
        let server = makeServer()
        server.lights.receivePilot(["state": true, "dimming": 60, "temp": 3000], from: "192.168.1.42")
        let response = await rpc(server, #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_lights","arguments":{}}}"#)
        let result = try! XCTUnwrap(response["result"] as? [String: Any])
        let content = try! XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try! XCTUnwrap(content.first?["text"] as? String)
        let bulbs = try! XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        XCTAssertEqual(bulbs.first?["ip"] as? String, "192.168.1.42")
        XCTAssertEqual(bulbs.first?["brightness"] as? Double, 60)
    }

    func testHTTPRequestParsing() async {
        let body = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let request = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let parsed = MCPServer.findHeaderEnd(Data(request.utf8))
        XCTAssertNotNil(parsed)
        let server = makeServer()
        let data = Data(request.utf8)
        let headerEnd = try! XCTUnwrap(parsed)
        let http = MCPHTTPRequest(method: "POST", path: "/mcp", body: Data(data[headerEnd...]))
        let response = await server.handleHTTP(http)
        XCTAssertEqual(response.status, "200 OK")
        let object = try! XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
        XCTAssertNotNil(object["result"])
    }
}
