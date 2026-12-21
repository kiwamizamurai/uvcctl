import Foundation

struct Endpoint: Codable {
    var url: String
    var model: String?
    var apiKeyEnv: String?
}

struct TranslatorSettings: Codable {
    var kind: String
    var url: String?
    var apiKeyEnv: String?
}

struct HUDSettings: Codable {
    var enabled: Bool?
    var corners: [Bool]?
    var topLeft: [String]?
    var topRight: [String]?
    var bottomLeft: [String]?
    var bottomRight: [String]?
    var grid: Int?
    var zebra: Bool?
    var histogram: Bool?
    var invertPan: Bool?
    var invertTilt: Bool?
}

struct Config: Codable {
    var endpoints: [String: Endpoint]?
    var defaultEndpoint: String?
    var hud: HUDSettings?
    var presets: [String: [String: [Int]]]?
    var translator: TranslatorSettings?
    var detectors: [String: String]?
    var liveDetectors: [String: String]?

    static var url: URL {
        if let p = ProcessInfo.processInfo.environment["UVCCTL_CONFIG"] { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/uvcctl/config.json")
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return c
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Config.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(self).write(to: Config.url, options: .atomic)
    }

    func endpoint(named name: String?) throws -> Endpoint {
        let all = endpoints ?? [:]
        if let name {
            guard let e = all[name] else { throw CLIError("unknown endpoint '\(name)' (run `uvcctl endpoint list`)") }
            return e
        }
        if let d = defaultEndpoint, let e = all[d] { return e }
        if all.count == 1, let e = all.values.first { return e }
        throw CLIError("no endpoint selected; use --endpoint NAME, or add one with `uvcctl endpoint add NAME URL MODEL`")
    }
}
