import XCTest
@testable import uvcctl

final class ChatClientTests: XCTestCase {
    private func reply(_ text: String) -> (status: Int, body: Data) {
        MockServer.json(["choices": [["message": ["role": "assistant", "content": text]]]])
    }

    func testListsModels() throws {
        let s = try MockServer { _ in MockServer.json(["data": [["id": "m1"], ["id": "m2"]]]) }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: nil, apiKeyEnv: nil), timeout: 5)
        XCTAssertEqual(try client.models(), ["m1", "m2"])
        XCTAssertEqual(s.requests.first?.method, "GET")
        XCTAssertEqual(s.requests.first?.path, "/v1/models")
    }

    func testSendsAnOpenAICompatibleVisionRequest() throws {
        let s = try MockServer { _ in self.reply("a cat") }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "llava", apiKeyEnv: nil), timeout: 5)
        let answer = try client.complete(system: "be brief", prompt: "what is it?", image: Data([0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(answer, "a cat")
        let req = try XCTUnwrap(s.requests.first)
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.path, "/v1/chat/completions")
        let body = try XCTUnwrap(req.json)
        XCTAssertEqual(body["model"] as? String, "llava")
        XCTAssertEqual(body["stream"] as? Bool, false)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "system")
        XCTAssertEqual(messages.first?["content"] as? String, "be brief")
        let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertEqual(content[0]["type"] as? String, "text")
        XCTAssertEqual(content[0]["text"] as? String, "what is it?")
        XCTAssertEqual(content[1]["type"] as? String, "image_url")
        let url = try XCTUnwrap((content[1]["image_url"] as? [String: Any])?["url"] as? String)
        XCTAssertEqual(url, "data:image/jpeg;base64,/9j/")
    }

    func testTextOnlyRequestHasNoImagePart() throws {
        let s = try MockServer { _ in self.reply("ok") }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5)
        _ = try client.complete(system: nil, prompt: "hi", maxTokens: 8)
        let body = try XCTUnwrap(s.requests.first?.json)
        XCTAssertEqual(body["max_tokens"] as? Int, 8)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual((messages[0]["content"] as? [[String: Any]])?.count, 1)
    }

    func testFallsBackToTheFirstServedModel() throws {
        let s = try MockServer { r in r.path.hasSuffix("/models") ? MockServer.json(["data": [["id": "served"]]]) : self.reply("x") }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: nil, apiKeyEnv: nil), timeout: 5)
        _ = try client.complete(system: nil, prompt: "hi")
        XCTAssertEqual(s.requests.last?.json?["model"] as? String, "served")
    }

    func testSendsTheApiKeyFromTheNamedEnvironmentVariable() throws {
        setenv("UVCCTL_TEST_KEY", "sekret", 1)
        defer { unsetenv("UVCCTL_TEST_KEY") }
        let s = try MockServer { _ in self.reply("ok") }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: "UVCCTL_TEST_KEY"), timeout: 5)
        _ = try client.complete(system: nil, prompt: "hi")
        XCTAssertEqual(s.requests.first?.headers["authorization"], "Bearer sekret")
    }

    func testNoAuthorizationHeaderWithoutAKey() throws {
        let s = try MockServer { _ in self.reply("ok") }
        _ = try ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5).complete(system: nil, prompt: "hi")
        XCTAssertNil(s.requests.first?.headers["authorization"])
    }

    func testAcceptsAFullChatCompletionsURL() throws {
        let s = try MockServer { _ in self.reply("ok") }
        let client = ChatClient(endpoint: Endpoint(url: s.url + "/chat/completions/", model: "m", apiKeyEnv: nil), timeout: 5)
        _ = try client.complete(system: nil, prompt: "hi")
        XCTAssertEqual(s.requests.first?.path, "/v1/chat/completions")
    }

    func testContentGivenAsPartsIsJoined() throws {
        let s = try MockServer { _ in
            MockServer.json(["choices": [["message": ["content": [["type": "text", "text": "a"], ["type": "text", "text": "b"]]]]]])
        }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5)
        XCTAssertEqual(try client.complete(system: nil, prompt: "hi"), "ab")
    }

    func testHTTPErrorsIncludeStatusAndBody() throws {
        let s = try MockServer { _ in MockServer.json(["error": "model not found"], status: 404) }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5)
        XCTAssertThrowsError(try client.complete(system: nil, prompt: "hi")) {
            XCTAssertTrue("\($0)".contains("HTTP 404"))
            XCTAssertTrue("\($0)".contains("model not found"))
        }
    }

    func testUnexpectedResponseShapeIsReported() throws {
        let s = try MockServer { _ in MockServer.json(["nope": true]) }
        let client = ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5)
        XCTAssertThrowsError(try client.complete(system: nil, prompt: "hi"))
    }

    func testUnreachableServerIsReported() {
        let client = ChatClient(endpoint: Endpoint(url: "http://127.0.0.1:1/v1", model: "m", apiKeyEnv: nil), timeout: 2)
        XCTAssertThrowsError(try client.complete(system: nil, prompt: "hi")) {
            XCTAssertTrue("\($0)".contains("failed"))
        }
    }
}

final class TranslatorTests: XCTestCase {
    func testLLMTranslatorAsksOncePerStringAndCleansTheAnswer() throws {
        var n = 0
        let s = try MockServer { _ in
            n += 1
            return MockServer.json(["choices": [["message": ["content": n == 1 ? "\"\u{3053}\u{3093}\u{306B}\u{3061}\u{306F}\"" : "```\n\u{51FA}\u{53E3}\n```"]]]])
        }
        let t = LLMTranslator(client: ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5), target: "Japanese")
        XCTAssertEqual(try t.translate(["Hello", "Exit"]), ["\u{3053}\u{3093}\u{306B}\u{3061}\u{306F}", "\u{51FA}\u{53E3}"])
        XCTAssertEqual(s.requests.count, 2)
        let messages = try XCTUnwrap(s.requests[0].json?["messages"] as? [[String: Any]])
        XCTAssertTrue((messages.first?["content"] as? String ?? "").contains("Japanese"))
        XCTAssertEqual(messages.last?["content"] as? [[String: Any]] != nil, true)
    }

    func testLLMTranslatorRejectsAnEmptyAnswer() throws {
        let s = try MockServer { _ in MockServer.json(["choices": [["message": ["content": "  "]]]]) }
        let t = LLMTranslator(client: ChatClient(endpoint: Endpoint(url: s.url, model: "m", apiKeyEnv: nil), timeout: 5), target: "ja")
        XCTAssertThrowsError(try t.translate(["a"]))
    }

    func testCleanStripsQuotesAndFences() {
        XCTAssertEqual(LLMTranslator.clean(" \"hi\" "), "hi")
        XCTAssertEqual(LLMTranslator.clean("'x'"), "x")
        XCTAssertEqual(LLMTranslator.clean("plain"), "plain")
        XCTAssertEqual(LLMTranslator.clean("\u{300C}a\u{300D}"), "a")
    }

    func testLibreTranslateRequestAndResponse() throws {
        let s = try MockServer { req in
            let q = req.json?["q"] as? [String] ?? []
            return MockServer.json(["translatedText": q.map { "ja:" + $0 }])
        }
        let t = LibreTranslator(url: "http://127.0.0.1:\(s.port)", apiKeyEnv: nil, target: "ja")
        XCTAssertEqual(try t.translate(["a", "b"]), ["ja:a", "ja:b"])
        let req = try XCTUnwrap(s.requests.first)
        XCTAssertEqual(req.path, "/translate")
        XCTAssertEqual(req.json?["target"] as? String, "ja")
        XCTAssertEqual(req.json?["source"] as? String, "auto")
        XCTAssertEqual(req.json?["format"] as? String, "text")
    }

    func testLibreTranslateReportsServerErrors() throws {
        let s = try MockServer { _ in MockServer.json(["error": "Invalid API key"]) }
        let t = LibreTranslator(url: "http://127.0.0.1:\(s.port)/translate", apiKeyEnv: nil, target: "ja")
        XCTAssertThrowsError(try t.translate(["a"])) { XCTAssertTrue("\($0)".contains("Invalid API key")) }
    }

    func testCachedTranslatorAsksOnlyForNewStrings() throws {
        let s = try MockServer { req in
            MockServer.json(["translatedText": (req.json?["q"] as? [String] ?? []).map { $0.uppercased() }])
        }
        let cached = CachedTranslator(LibreTranslator(url: "http://127.0.0.1:\(s.port)", apiKeyEnv: nil, target: "ja"))
        XCTAssertEqual(try cached.translate(["a", "b"]), ["A", "B"])
        XCTAssertEqual(try cached.translate(["a", "b"]), ["A", "B"])
        XCTAssertEqual(s.requests.count, 1)
        XCTAssertEqual(try cached.translate(["a", "c"]), ["A", "C"])
        XCTAssertEqual(s.requests.count, 2)
        XCTAssertEqual(s.requests.last?.json?["q"] as? [String], ["c"])
    }

    func testCachedTranslatorSkipsBlankStrings() throws {
        let s = try MockServer { _ in MockServer.json(["translatedText": [String]()]) }
        let cached = CachedTranslator(LibreTranslator(url: "http://127.0.0.1:\(s.port)", apiKeyEnv: nil, target: "ja"))
        XCTAssertEqual(try cached.translate(["  ", ""]), ["  ", ""])
        XCTAssertTrue(s.requests.isEmpty)
    }

    func testTranslatorSelection() throws {
        var config = Config()
        config.endpoints = ["e": Endpoint(url: "http://e/v1", model: "m", apiKeyEnv: nil)]
        XCTAssertNoThrow(try makeTranslator(spec: nil, target: "ja", config: config, endpointName: nil))
        XCTAssertNoThrow(try makeTranslator(spec: "libretranslate:http://localhost:5000", target: "ja", config: config, endpointName: nil))
        XCTAssertThrowsError(try makeTranslator(spec: "libretranslate", target: "ja", config: config, endpointName: nil))
        XCTAssertThrowsError(try makeTranslator(spec: "magic", target: "ja", config: config, endpointName: nil))
        XCTAssertThrowsError(try makeTranslator(spec: "llm", target: "ja", config: Config(), endpointName: nil))
    }
}

final class StreamHostCheckTests: XCTestCase {
    private func req(host: String?) -> String {
        "GET /snapshot.jpg HTTP/1.1\r\n" + (host.map { "Host: \($0)\r\n" } ?? "") + "\r\n"
    }

    func testLoopbackNamesAreAccepted() {
        for h in ["localhost:8080", "127.0.0.1:8080", "127.0.0.1", "[::1]:8080", "LOCALHOST:1"] {
            XCTAssertTrue(StreamServer.hostAllowed(req(host: h), loopback: true), h)
        }
    }

    func testForeignHostsAreRefusedOnLoopback() {
        for h in ["evil.example", "evil.example:8080", "127.0.0.1.evil.example:8080", "192.168.1.5:8080"] {
            XCTAssertFalse(StreamServer.hostAllowed(req(host: h), loopback: true), h)
        }
        XCTAssertFalse(StreamServer.hostAllowed(req(host: nil), loopback: true))
    }

    func testAnyHostIsAcceptedWhenTheUserChoseToExpose() {
        XCTAssertTrue(StreamServer.hostAllowed(req(host: "cam.lan:8080"), loopback: false))
    }
}
