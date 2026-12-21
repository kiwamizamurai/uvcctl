import ArgumentParser
import Foundation

let endpointPresets: [String: (url: String, keyEnv: String?)] = [
    "ollama": ("http://localhost:11434/v1", nil),
    "lmstudio": ("http://localhost:1234/v1", nil),
    "llamacpp": ("http://localhost:8080/v1", nil),
    "mlx": ("http://localhost:8080/v1", nil),
    "vllm": ("http://localhost:8000/v1", nil),
    "openai": ("https://api.openai.com/v1", "OPENAI_API_KEY"),
]

func isLoopbackHost(_ host: String?) -> Bool {
    guard let host else { return false }
    return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
}

struct ChatClient {
    let endpoint: Endpoint
    var timeout: TimeInterval = 120

    private var base: String {
        var b = endpoint.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if b.hasSuffix("/chat/completions") { b = String(b.dropLast("/chat/completions".count)) }
        return b
    }

    private func request(_ path: String, body: Data? = nil) throws -> Data {
        guard let url = URL(string: base + path) else { throw CLIError("invalid endpoint URL '\(endpoint.url)'") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        if let body {
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let env = endpoint.apiKeyEnv, let key = ProcessInfo.processInfo.environment[env], !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let sem = DispatchSemaphore(value: 0)
        var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
        URLSession.shared.dataTask(with: req) { result = ($0, $1, $2); sem.signal() }.resume()
        sem.wait()
        if let e = result.2 { throw CLIError("request to \(url.host ?? endpoint.url) failed: \(e.localizedDescription)") }
        let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        let data = result.0 ?? Data()
        guard (200..<300).contains(code) else {
            let snippet = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw CLIError("endpoint answered HTTP \(code): \(snippet)")
        }
        return data
    }

    func models() throws -> [String] {
        let data = try request("/models")
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["id"] as? String }
    }

    func resolvedModel() throws -> String {
        if let m = endpoint.model, !m.isEmpty { return m }
        if let first = try models().first { return first }
        throw CLIError("the endpoint has no model; pass --model or run `uvcctl endpoint add NAME URL MODEL`")
    }

    func complete(system: String?, prompt: String, image: Data? = nil, mime: String = "image/jpeg", maxTokens: Int? = nil) throws -> String {
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        if let image {
            content.append(["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(image.base64EncodedString())"]])
        }
        var messages: [[String: Any]] = []
        if let system, !system.isEmpty { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": content])
        var body: [String: Any] = ["model": try resolvedModel(), "messages": messages, "stream": false]
        if let maxTokens { body["max_tokens"] = maxTokens }
        let data = try request("/chat/completions", body: try JSONSerialization.data(withJSONObject: body))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (obj["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any] else {
            throw CLIError("unexpected response from the endpoint")
        }
        if let s = message["content"] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let parts = message["content"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw CLIError("the response contained no text")
    }

    func noteSending(bytes: Int) {
        let host = URL(string: endpoint.url)?.host
        if !isLoopbackHost(host) {
            note("sending 1 frame (\(bytes / 1024) KB) to \(host ?? endpoint.url)")
        }
    }
}

let defaultAskPrompt = "Describe what the camera sees in one or two sentences."

protocol TextTranslator {
    func translate(_ strings: [String]) throws -> [String]
}

struct LLMTranslator: TextTranslator {
    let client: ChatClient
    let target: String

    func translate(_ strings: [String]) throws -> [String] {
        let system = "Translate the user's text into \(target). Reply with the translation only: no quotes, no notes, no explanation."
        let lock = NSLock()
        var results = [String?](repeating: nil, count: strings.count)
        var failure: Error?
        DispatchQueue.concurrentPerform(iterations: strings.count) { i in
            do {
                let cleaned = LLMTranslator.clean(try client.complete(system: system, prompt: strings[i], maxTokens: 256))
                guard !cleaned.isEmpty else { throw CLIError("the translator returned an empty answer for '\(strings[i])'") }
                lock.lock(); results[i] = cleaned; lock.unlock()
            } catch {
                lock.lock(); failure = failure ?? error; lock.unlock()
            }
        }
        if let failure { throw failure }
        return results.compactMap { $0 }
    }

    static func clean(_ reply: String) -> String {
        var s = reply.replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("\u{300C}", "\u{300D}"), ("\u{201C}", "\u{201D}")]
        for (open, close) in pairs where s.count >= 2 && s.first == open && s.last == close {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }
}

struct LibreTranslator: TextTranslator {
    let url: String
    let apiKeyEnv: String?
    let target: String

    func translate(_ strings: [String]) throws -> [String] {
        let base = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: base.hasSuffix("/translate") ? base : base + "/translate") else { throw CLIError("invalid translator URL") }
        var body: [String: Any] = ["q": strings, "source": "auto", "target": target, "format": "text"]
        if let env = apiKeyEnv, let k = ProcessInfo.processInfo.environment[env] { body["api_key"] = k }
        var req = URLRequest(url: u, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let sem = DispatchSemaphore(value: 0)
        var out: (Data?, Error?) = (nil, nil)
        URLSession.shared.dataTask(with: req) { d, _, e in out = (d, e); sem.signal() }.resume()
        sem.wait()
        if let e = out.1 { throw CLIError("translator request failed: \(e.localizedDescription)") }
        guard let d = out.0, let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw CLIError("unexpected translator response")
        }
        if let arr = obj["translatedText"] as? [String], arr.count == strings.count { return arr }
        if let one = obj["translatedText"] as? String, strings.count == 1 { return [one] }
        throw CLIError("translator error: \(obj["error"] as? String ?? "unknown")")
    }
}

final class CachedTranslator {
    private let inner: TextTranslator
    private var cache: [String: String] = [:]
    private let lock = NSLock()

    init(_ inner: TextTranslator) { self.inner = inner }

    func translate(_ strings: [String]) throws -> [String] {
        lock.lock()
        let missing = Array(Set(strings.filter { cache[$0] == nil && !$0.trimmingCharacters(in: .whitespaces).isEmpty }))
        lock.unlock()
        if !missing.isEmpty {
            let out = try inner.translate(missing)
            lock.lock()
            for (k, v) in zip(missing, out) { cache[k] = v }
            lock.unlock()
        }
        lock.lock(); defer { lock.unlock() }
        return strings.map { cache[$0] ?? $0 }
    }
}

func makeTranslator(spec: String?, target: String, config: Config, endpointName: String?) throws -> CachedTranslator {
    let choice = spec ?? config.translator?.kind ?? "llm"
    if choice == "llm" {
        return CachedTranslator(LLMTranslator(client: ChatClient(endpoint: try config.endpoint(named: endpointName), timeout: 60), target: target))
    }
    if choice.hasPrefix("libretranslate") {
        var url = config.translator?.url
        if let i = choice.firstIndex(of: ":") { url = String(choice[choice.index(after: i)...]) }
        guard let url, !url.isEmpty else {
            throw CLIError("give the LibreTranslate URL, for example --translator libretranslate:http://localhost:5000")
        }
        return CachedTranslator(LibreTranslator(url: url, apiKeyEnv: config.translator?.apiKeyEnv, target: target))
    }
    throw ValidationError("--translator must be 'llm' or 'libretranslate:URL'")
}
