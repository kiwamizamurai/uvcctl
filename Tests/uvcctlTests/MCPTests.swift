import XCTest
@testable import uvcctl

final class MCPTests: XCTestCase {
    private var calls: [(String, [String: Any])] = []
    private lazy var server = MCPServer(runner: { [unowned self] name, args in
        self.calls.append((name, args))
        return ["content": [["type": "text", "text": "ran \(name)"]], "isError": false]
    })

    private let meta: [String: Any] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                       "io.modelcontextprotocol/clientCapabilities": [String: Any]()]

    private func request(_ method: String, _ params: [String: Any] = [:], id: Any = 1, withMeta: Bool = true) -> [String: Any] {
        var p = params
        if withMeta { p["_meta"] = meta }
        return ["jsonrpc": "2.0", "id": id, "method": method, "params": p]
    }

    private func result(_ r: [String: Any]?, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let reply = try XCTUnwrap(r, file: file, line: line)
        return try XCTUnwrap(reply["result"] as? [String: Any], "expected a result: \(reply)", file: file, line: line)
    }

    private func error(_ r: [String: Any]?, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let reply = try XCTUnwrap(r, file: file, line: line)
        return try XCTUnwrap(reply["error"] as? [String: Any], "expected an error: \(reply)", file: file, line: line)
    }

    func testDiscoverAdvertisesVersionToolsAndCaching() throws {
        let r = try result(server.respond(to: request("server/discover")))
        XCTAssertEqual(r["resultType"] as? String, "complete")
        XCTAssertEqual(r["supportedVersions"] as? [String], ["2026-07-28"])
        XCTAssertNotNil((r["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual(r["cacheScope"] as? String, "public")
        XCTAssertGreaterThan(r["ttlMs"] as? Int ?? 0, 0)
        let info = (r["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any]
        XCTAssertEqual(info?["name"] as? String, "uvcctl")
        XCTAssertEqual(info?["version"] as? String, uvcctlVersion)
        XCTAssertFalse((r["instructions"] as? String ?? "").isEmpty)
    }

    func testEveryResultCarriesResultTypeAndServerInfo() throws {
        for m in ["server/discover", "tools/list"] {
            let r = try result(server.respond(to: request(m)))
            XCTAssertEqual(r["resultType"] as? String, "complete", m)
            XCTAssertNotNil((r["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"], m)
        }
    }

    func testToolsListIsCompleteAndDeterministic() throws {
        let first = try result(server.respond(to: request("tools/list")))
        let second = try result(server.respond(to: request("tools/list", id: 2)))
        let a = try XCTUnwrap(first["tools"] as? [[String: Any]])
        let b = try XCTUnwrap(second["tools"] as? [[String: Any]])
        XCTAssertEqual(a.compactMap { $0["name"] as? String },
                       ["list_cameras", "list_controls", "get_control", "set_control", "reset_controls", "capture", "detect", "ask"])
        XCTAssertEqual(a.compactMap { $0["name"] as? String }, b.compactMap { $0["name"] as? String })
        XCTAssertEqual(first["cacheScope"] as? String, "public")
        XCTAssertNotNil(first["ttlMs"] as? Int)
    }

    func testEveryToolHasASchemaAndAnnotations() throws {
        let r = try result(server.respond(to: request("tools/list")))
        for t in try XCTUnwrap(r["tools"] as? [[String: Any]]) {
            let name = t["name"] as? String ?? "?"
            XCTAssertNotNil(name.range(of: "^[A-Za-z0-9_.-]{1,128}$", options: .regularExpression), name)
            XCTAssertFalse((t["description"] as? String ?? "").isEmpty, name)
            XCTAssertFalse((t["title"] as? String ?? "").isEmpty, name)
            let schema = try XCTUnwrap(t["inputSchema"] as? [String: Any], name)
            XCTAssertEqual(schema["type"] as? String, "object", name)
            let ann = try XCTUnwrap(t["annotations"] as? [String: Any], name)
            for k in ["readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint"] { XCTAssertNotNil(ann[k] as? Bool, "\(name).\(k)") }
        }
    }

    func testOnlyAskReachesOutsideTheComputer() {
        XCTAssertEqual(mcpTools.filter(\.openWorld).map(\.name), ["ask"])
        XCTAssertEqual(mcpTools.filter { !$0.readOnly }.map(\.name), ["set_control", "reset_controls"])
    }

    func testRequestWithoutProtocolVersionIsRejected() throws {
        let e = try error(server.respond(to: request("tools/list", withMeta: false)))
        XCTAssertEqual(e["code"] as? Int, -32602)
        XCTAssertTrue((e["message"] as? String ?? "").contains("protocolVersion"))
    }

    func testUnsupportedVersionListsWhatIsSupported() throws {
        var req = request("tools/list")
        req["params"] = ["_meta": ["io.modelcontextprotocol/protocolVersion": "1900-01-01"]]
        let e = try error(server.respond(to: req))
        XCTAssertEqual(e["code"] as? Int, -32022)
        let data = try XCTUnwrap(e["data"] as? [String: Any])
        XCTAssertEqual(data["supported"] as? [String], ["2026-07-28"])
        XCTAssertEqual(data["requested"] as? String, "1900-01-01")
    }

    func testInitializeNamesTheSupportedVersion() throws {
        let e = try error(server.respond(to: ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                              "params": ["protocolVersion": "2025-06-18"]]))
        XCTAssertEqual((e["data"] as? [String: Any])?["supported"] as? [String], ["2026-07-28"])
        XCTAssertTrue((e["message"] as? String ?? "").contains("2026-07-28"))
    }

    func testPingIsNotPartOfTheProtocolAnymore() throws {
        XCTAssertEqual(try error(server.respond(to: request("ping")))["code"] as? Int, -32601)
    }

    func testUnknownMethod() throws {
        XCTAssertEqual(try error(server.respond(to: request("resources/list")))["code"] as? Int, -32601)
    }

    func testUnknownToolIsAProtocolError() throws {
        let e = try error(server.respond(to: request("tools/call", ["name": "launch_missiles"])))
        XCTAssertEqual(e["code"] as? Int, -32602)
        XCTAssertEqual(e["message"] as? String, "Unknown tool: launch_missiles")
        XCTAssertTrue(calls.isEmpty)
    }

    func testToolCallNeedsAName() throws {
        XCTAssertEqual(try error(server.respond(to: request("tools/call")))["code"] as? Int, -32602)
    }

    func testArgumentsMustBeAnObject() throws {
        let e = try error(server.respond(to: request("tools/call", ["name": "get_control", "arguments": "zoom"])))
        XCTAssertEqual(e["code"] as? Int, -32602)
    }

    func testToolCallRunsTheToolAndWrapsTheResult() throws {
        let r = try result(server.respond(to: request("tools/call", ["name": "get_control", "arguments": ["name": "zoom"]])))
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0, "get_control")
        XCTAssertEqual(calls[0].1["name"] as? String, "zoom")
        XCTAssertEqual(r["resultType"] as? String, "complete")
        XCTAssertEqual(r["isError"] as? Bool, false)
        XCTAssertEqual((r["content"] as? [[String: Any]])?.first?["text"] as? String, "ran get_control")
    }

    func testToolExecutionErrorsStayResults() throws {
        let failing = MCPServer(runner: { _, _ in ["content": [["type": "text", "text": "zoom: 9 is above the maximum 4"]], "isError": true] })
        let r = try result(failing.respond(to: request("tools/call", ["name": "set_control", "arguments": ["name": "zoom", "value": [9]]])))
        XCTAssertEqual(r["isError"] as? Bool, true)
    }

    func testNotificationsGetNoReply() {
        XCTAssertNil(server.respond(to: ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 3]]))
    }

    func testIdsAreEchoedIncludingStrings() throws {
        let reply = try XCTUnwrap(server.respond(to: request("server/discover", id: "abc-1")))
        XCTAssertEqual(reply["id"] as? String, "abc-1")
        XCTAssertEqual(reply["jsonrpc"] as? String, "2.0")
    }

    func testMalformedInputYieldsJSONRPCErrors() throws {
        let parse = try XCTUnwrap(server.process(line: "{nope"))
        XCTAssertEqual((parse["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertTrue(parse["id"] is NSNull)
        let batch = try XCTUnwrap(server.process(line: "[]"))
        XCTAssertEqual((batch["error"] as? [String: Any])?["code"] as? Int, -32600)
        let notRequest = try XCTUnwrap(server.process(line: #"{"id":1}"#))
        XCTAssertEqual((notRequest["error"] as? [String: Any])?["code"] as? Int, -32600)
    }

    func testRepliesAreSingleLines() throws {
        let line = #"{"jsonrpc":"2.0","id":7,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#
        let reply = try XCTUnwrap(server.process(line: line))
        let data = try JSONSerialization.data(withJSONObject: reply)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\n"))
    }
}
