import Foundation
import Security

/// Minimal Claude Messages API client over URLSession (there is no official Swift SDK).
/// Credentials, in order: API key in the Keychain → ANTHROPIC_API_KEY → `ant` CLI login.
final class ClaudeClient: @unchecked Sendable {
    static let shared = ClaudeClient()
    static let model = "claude-opus-5-5"
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    struct Usage: Codable, Equatable {
        var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
        static func + (a: Usage, b: Usage) -> Usage {
            Usage(input: a.input + b.input, output: a.output + b.output,
                  cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite)
        }
        /// Approximate cost at Claude Opus 5.5 list prices ($4 in / $20 out per MTok,
        /// cache reads $0.20, 5-minute cache writes $5).
        var dollars: Double {
            (Double(input) * 4 + Double(output) * 20 + Double(cacheRead) * 0.2 + Double(cacheWrite) * 5) / 1_000_000
        }
        var summary: String {
            String(format: "%@ in · %@ out · %@ cached · ≈$%.2f%@", k(input + cacheWrite), k(output), k(cacheRead), dollars,
                   AI.backend == .claudeCode ? " API-equivalent (uses your plan)" : "")
        }
        private func k(_ n: Int) -> String { n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }
    }

    enum ClaudeError: LocalizedError {
        case noCredentials
        case unauthorized(String)
        case rateLimited(retryAfter: Double?)
        case overloaded
        case http(Int, String)
        case network(String)
        case refusal(String?)
        case truncated
        case badResponse(String)

        var errorDescription: String? {
            switch self {
            case .noCredentials:
                return "No Claude API credentials. Run `ant auth login` in Terminal, or paste an API key in DualSub Player ▸ Settings."
            case .unauthorized(let how):
                return "Claude rejected the credentials (\(how)). Run `ant auth login` again in Terminal, or check the API key in Settings."
            case .rateLimited(let s):
                return "Claude rate limit reached" + (s.map { String(format: "; try again in %.0f s", $0) } ?? "; try again shortly") + "."
            case .overloaded: return "Claude is overloaded right now; try again in a minute."
            case .http(let code, let msg): return "Claude API error \(code): \(msg)"
            case .network(let msg): return "Can't reach the Claude API: \(msg)"
            case .refusal(let why): return "Claude declined this request" + (why.map { ": \($0)" } ?? ".")
            case .truncated: return "The response was cut off (max_tokens)."
            case .badResponse(let s): return "Unexpected response from Claude: \(s)"
            }
        }
    }

    // MARK: - Credentials

    enum Credential { case apiKey(String), bearer(String) }
    private var cachedBearer: (token: String, at: Date)?
    private let lock = NSLock()

    static let keychainService = "DualSubPlayer.anthropic"

    static func storedAPIKey() -> String? {
        var item: CFTypeRef?
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService,
                                  kSecAttrAccount: "api-key", kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data,
              let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    @discardableResult
    static func storeAPIKey(_ key: String?) -> Bool {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService, kSecAttrAccount: "api-key"]
        SecItemDelete(base as CFDictionary)
        guard let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        var add = base
        add[kSecValueData] = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func antPath() -> String? {
        let candidates = ["/opt/homebrew/bin/ant", "/usr/local/bin/ant", NSHomeDirectory() + "/.local/bin/ant"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Short description of which credential will be used (for Settings).
    func credentialSource() -> String {
        if Self.storedAPIKey() != nil { return "API key from the Keychain" }
        if let k = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !k.isEmpty { return "ANTHROPIC_API_KEY environment variable" }
        if Self.antPath() != nil { return (try? antToken()) != nil ? "`ant` CLI login" : "`ant` is installed but not logged in" }
        return "none"
    }

    private func antToken() throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let c = cachedBearer, Date().timeIntervalSince(c.at) < 300 { return c.token }
        guard let ant = Self.antPath() else { throw ClaudeError.noCredentials }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ant)
        p.arguments = ["auth", "print-credentials", "--access-token"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.terminationStatus == 0, !token.isEmpty, !token.contains(" ") else { throw ClaudeError.noCredentials }
        cachedBearer = (token, Date())
        return token
    }

    private func clearBearer() { lock.withLock { cachedBearer = nil } }

    func credential() throws -> Credential {
        if let k = Self.storedAPIKey() { return .apiKey(k) }
        if let k = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !k.isEmpty { return .apiKey(k) }
        return .bearer(try antToken())
    }

    // MARK: - Requests

    /// Sends one Messages request asking for JSON that matches `schema` and returns the decoded JSON object.
    /// `system` blocks are sent as given (put `cache_control` on the last stable one).
    func json(system: [[String: Any]], user: String, schema: [String: Any], maxTokens: Int = 16000,
              effort: String = "medium", model: String? = nil) async throws -> (Any, Usage) {
        let body: [String: Any] = [
            "model": model ?? Self.model,
            "max_tokens": maxTokens,
            "fallbacks": "default",
            "system": system,
            "output_config": ["effort": effort, "format": ["type": "json_schema", "schema": schema]],
            "messages": [["role": "user", "content": user]],
        ]
        let (text, usage) = try await sendWithRetry(try JSONSerialization.data(withJSONObject: body))
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            throw ClaudeError.badResponse("output was not valid JSON")
        }
        return (json, usage)
    }

    /// Plain-text request (used for Explain on the API backend).
    func text(system: String, user: String, model: String, effort: String = "low", maxTokens: Int = 4000) async throws -> (String, Usage) {
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "fallbacks": "default",
            "system": system,
            "output_config": ["effort": effort],
            "messages": [["role": "user", "content": user]],
        ]
        return try await sendWithRetry(try JSONSerialization.data(withJSONObject: body))
    }

    private func sendWithRetry(_ payload: Data) async throws -> (String, Usage) {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await send(payload)
            } catch ClaudeError.rateLimited(let after) where attempt < 4 {
                try await Task.sleep(nanoseconds: UInt64((after ?? Double(5 * attempt)) * 1e9))
            } catch ClaudeError.overloaded where attempt < 4 {
                try await Task.sleep(nanoseconds: UInt64(Double(4 * attempt) * 1e9))
            } catch ClaudeError.unauthorized(let how) where attempt == 1 && how.contains("ant") {
                clearBearer()   // token may have just expired
            }
        }
    }

    private func send(_ payload: Data) async throws -> (String, Usage) {
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 600)
        req.httpMethod = "POST"
        req.httpBody = payload
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        let how: String
        switch try credential() {
        case .apiKey(let k): req.setValue(k, forHTTPHeaderField: "x-api-key"); how = "API key"
        case .bearer(let t): req.setValue("Bearer \(t)", forHTTPHeaderField: "authorization"); how = "ant login"
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw ClaudeError.network(error.localizedDescription) }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let apiMessage = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
        switch status {
        case 200: break
        case 401, 403: throw ClaudeError.unauthorized(how)
        case 429:
            let after = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
            throw ClaudeError.rateLimited(retryAfter: after)
        case 529, 500, 502, 503: throw ClaudeError.overloaded
        default: throw ClaudeError.http(status, apiMessage)
        }
        guard let obj else { throw ClaudeError.badResponse("not JSON") }
        var usage = Usage()
        if let u = obj["usage"] as? [String: Any] {
            usage.input = u["input_tokens"] as? Int ?? 0
            usage.output = u["output_tokens"] as? Int ?? 0
            usage.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
            usage.cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
        }
        // Check why it stopped before reading the content.
        switch obj["stop_reason"] as? String {
        case "refusal":
            let details = obj["stop_details"] as? [String: Any]
            throw ClaudeError.refusal((details?["explanation"] as? String) ?? (details?["category"] as? String))
        case "max_tokens": throw ClaudeError.truncated
        default: break
        }
        let text = (obj["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined()
        return (text, usage)
    }
}
