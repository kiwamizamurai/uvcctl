import XCTest
@testable import uvcctl

final class ConfigTests: XCTestCase {
    private var path = ""

    override func setUp() {
        path = NSTemporaryDirectory() + "uvcctl-test-\(UUID().uuidString)/config.json"
        setenv("UVCCTL_CONFIG", path, 1)
    }

    override func tearDown() {
        unsetenv("UVCCTL_CONFIG")
        try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
    }

    func testPathComesFromTheEnvironment() {
        XCTAssertEqual(Config.url.path, path)
    }

    func testDefaultPathIsUnderDotConfig() {
        unsetenv("UVCCTL_CONFIG")
        XCTAssertTrue(Config.url.path.hasSuffix("/.config/uvcctl/config.json"))
    }

    func testMissingFileLoadsAnEmptyConfig() {
        let c = Config.load()
        XCTAssertNil(c.endpoints)
        XCTAssertNil(c.presets)
    }

    func testCorruptFileLoadsAnEmptyConfig() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertNil(Config.load().endpoints)
    }

    func testSaveCreatesDirectoriesAndRoundTrips() throws {
        var c = Config()
        c.endpoints = ["home": Endpoint(url: "http://10.0.0.5:11434/v1", model: "qwen2.5vl", apiKeyEnv: nil)]
        c.defaultEndpoint = "home"
        c.presets = ["desk": ["zoom": [2], "pan-tilt": [3600, -3600]]]
        c.hud = HUDSettings(enabled: false, corners: [true, false, true, false], grid: 2)
        c.translator = TranslatorSettings(kind: "libretranslate", url: "http://localhost:5000", apiKeyEnv: nil)
        try c.save()
        let back = Config.load()
        XCTAssertEqual(back.endpoints?["home"]?.model, "qwen2.5vl")
        XCTAssertEqual(back.defaultEndpoint, "home")
        XCTAssertEqual(back.presets?["desk"]?["pan-tilt"], [3600, -3600])
        XCTAssertEqual(back.hud?.corners, [true, false, true, false])
        XCTAssertEqual(back.hud?.grid, 2)
        XCTAssertEqual(back.translator?.url, "http://localhost:5000")
    }

    func testEndpointLookup() throws {
        var c = Config()
        c.endpoints = ["a": Endpoint(url: "http://a/v1", model: nil, apiKeyEnv: nil),
                       "b": Endpoint(url: "http://b/v1", model: "m", apiKeyEnv: nil)]
        XCTAssertThrowsError(try c.endpoint(named: nil))
        XCTAssertEqual(try c.endpoint(named: "b").url, "http://b/v1")
        XCTAssertThrowsError(try c.endpoint(named: "zzz"))
        c.defaultEndpoint = "a"
        XCTAssertEqual(try c.endpoint(named: nil).url, "http://a/v1")
    }

    func testSingleEndpointIsUsedWithoutADefault() throws {
        var c = Config()
        c.endpoints = ["only": Endpoint(url: "http://only/v1", model: nil, apiKeyEnv: nil)]
        XCTAssertEqual(try c.endpoint(named: nil).url, "http://only/v1")
    }

    func testNoEndpointsGivesAHelpfulError() {
        XCTAssertThrowsError(try Config().endpoint(named: nil)) {
            XCTAssertTrue("\($0)".contains("endpoint add"))
        }
    }

    func testEndpointPresetsAreLocalAndWellFormed() {
        for (name, p) in endpointPresets {
            XCTAssertNotNil(URL(string: p.url), name)
            XCTAssertTrue(p.url.hasSuffix("/v1"), name)
        }
        XCTAssertEqual(endpointPresets["ollama"]?.url, "http://localhost:11434/v1")
        XCTAssertEqual(endpointPresets["openai"]?.keyEnv, "OPENAI_API_KEY")
    }

    func testLoopbackDetection() {
        XCTAssertTrue(isLoopbackHost("localhost"))
        XCTAssertTrue(isLoopbackHost("127.0.0.1"))
        XCTAssertFalse(isLoopbackHost("192.168.1.10"))
        XCTAssertFalse(isLoopbackHost(nil))
    }
}
