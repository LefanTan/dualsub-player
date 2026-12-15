import CryptoKit
import Foundation

/// Which service answers AI requests.
enum AIBackend: String, CaseIterable, Identifiable {
    case claudeCode   // the user's Claude subscription, through the `claude` CLI
    case api          // Anthropic API (API key / ant login), billed per token
    var id: String { rawValue }
    var label: String { self == .claudeCode ? "Claude subscription (Claude Code)" : "Anthropic API (billed per use)" }
}

/// One entry point for AI requests that return JSON matching a schema.
enum AI {
    static var backend: AIBackend {
        AIBackend(rawValue: UserDefaults.standard.string(forKey: "aiBackend") ?? "") ?? .claudeCode
    }

    /// - Parameters:
    ///   - instructions: stable system prompt.
    ///   - context: large stable context (e.g. the whole episode script); cached by the API backend.
    ///   - user: the request itself.
    static func json(instructions: String, context: String? = nil, user: String, schema: [String: Any],
                     effort: String = "medium") async throws -> (Any, ClaudeClient.Usage) {
        if ProcessInfo.processInfo.environment["DUALSUB_AI_MOCK"] == "1" { return MockAI.respond(user: user, schema: schema) }
        switch backend {
        case .claudeCode:
            return try await ClaudeCodeCLI.shared.json(instructions: instructions, context: context, user: user, schema: schema, effort: effort)
        case .api:
            var system: [[String: Any]] = [["type": "text", "text": instructions]]
            if let context { system.append(["type": "text", "text": context]) }
            system[system.count - 1]["cache_control"] = ["type": "ephemeral"]
            return try await ClaudeClient.shared.json(system: system, user: user, schema: schema, effort: effort)
        }
    }

    static func statusDescription() -> String {
        switch backend {
        case .claudeCode: return ClaudeCodeCLI.shared.statusDescription()
        case .api: return "Credentials: " + ClaudeClient.shared.credentialSource()
        }
    }
}

/// Runs the official Claude Code CLI in headless mode (`claude -p`), so requests use the
/// user's own Claude subscription login. The app never reads Claude Code's credentials.
final class ClaudeCodeCLI: @unchecked Sendable {
    static let shared = ClaudeCodeCLI()

    enum CLIError: LocalizedError {
        case notInstalled, notLoggedIn(String), usageLimit(String), failed(String), badOutput(String)
        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Claude Code isn't installed. Install it (https://claude.com/claude-code), then run `claude` once in Terminal to sign in with your Claude account. Or choose the Anthropic API in Settings."
            case .notLoggedIn(let m): return "Claude Code isn't signed in (\(m)). Run `claude` in Terminal and use /login."
            case .usageLimit(let m): return "Your Claude plan's usage limit is reached: \(m)"
            case .failed(let m): return "Claude Code failed: \(m)"
            case .badOutput(let m): return "Unexpected output from Claude Code: \(m)"
            }
        }
    }

    private var helpText: String?
    private let lock = NSLock()

    func executable() -> String? {
        if let p = UserDefaults.standard.string(forKey: "claudePath"), !p.isEmpty, FileManager.default.isExecutableFile(atPath: p) { return p }
        if let p = ProcessInfo.processInfo.environment["DUALSUB_CLAUDE_PATH"], FileManager.default.isExecutableFile(atPath: p) { return p }
        let home = NSHomeDirectory()
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude"]
        if let p = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return p }
        // Ask the login shell (apps started from Finder don't get the user's PATH).
        if let p = try? run("/bin/zsh", ["-lc", "command -v claude"], stdin: nil, timeout: 10).out
            .trimmingCharacters(in: .whitespacesAndNewlines), p.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    func statusDescription() -> String {
        guard let exe = executable() else { return "Claude Code CLI not found. Install Claude Code and run `claude` once to sign in." }
        let version = (try? run(exe, ["--version"], stdin: nil, timeout: 20).out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? "?"
        return "Using \(exe) (\(version)) on your Claude subscription"
    }

    private func supports(_ flag: String, exe: String) -> Bool {
        lock.lock()
        if helpText == nil { helpText = (try? run(exe, ["--help"], stdin: nil, timeout: 20))?.out ?? "" }
        let h = helpText ?? ""
        lock.unlock()
        return h.contains(flag)
    }

    func json(instructions: String, context: String?, user: String, schema: [String: Any], effort: String) async throws -> (Any, ClaudeClient.Usage) {
        guard let exe = executable() else { throw CLIError.notInstalled }
        let schemaData = try JSONSerialization.data(withJSONObject: schema)
        let schemaString = String(decoding: schemaData, as: UTF8.self)
        var args = ["-p", "--output-format", "json", "--model", "opus"]
        if supports("--tools", exe: exe) { args += ["--tools", ""] } else { args += ["--disallowedTools", "Bash,Edit,Write,Read,WebFetch,WebSearch,Glob,Grep,Task,NotebookEdit"] }
        if supports("--json-schema", exe: exe) { args += ["--json-schema", schemaString] }
        if supports("--no-session-persistence", exe: exe) { args.append("--no-session-persistence") }
        if supports("--strict-mcp-config", exe: exe) { args += ["--strict-mcp-config"] }
        if supports("--max-turns", exe: exe) { args += ["--max-turns", "3"] }
        if supports("--effort", exe: exe) { args += ["--effort", effort] }
        let jsonRule = "\n\nReply with only a JSON object (no prose, no code fences) that matches this JSON schema:\n" + schemaString
        if supports("--system-prompt", exe: exe) {
            args += ["--system-prompt", instructions + jsonRule]
        }
        var prompt = ""
        if !supports("--system-prompt", exe: exe) { prompt += instructions + jsonRule + "\n\n" }
        if let context { prompt += context + "\n\n" }
        prompt += user

        let result = try await runAsync(exe, args, stdin: prompt, timeout: 900)
        return try parse(result.out, stderr: result.err, status: result.status)
    }

    private func parse(_ out: String, stderr: String, status: Int32) throws -> (Any, ClaudeClient.Usage) {
        guard let start = out.firstIndex(of: "{"),
              let obj = (try? JSONSerialization.jsonObject(with: Data(out[start...].utf8))) as? [String: Any] else {
            let msg = (stderr + out).trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.localizedCaseInsensitiveContains("login") || msg.localizedCaseInsensitiveContains("auth") { throw CLIError.notLoggedIn(String(msg.prefix(200))) }
            throw CLIError.failed(String(msg.prefix(300)).isEmpty ? "exit status \(status)" : String(msg.prefix(300)))
        }
        var usage = ClaudeClient.Usage()
        if let u = obj["usage"] as? [String: Any] {
            usage.input = u["input_tokens"] as? Int ?? 0
            usage.output = u["output_tokens"] as? Int ?? 0
            usage.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
            usage.cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
        }
        let resultText = obj["result"] as? String ?? ""
        if obj["is_error"] as? Bool == true || (obj["subtype"] as? String).map({ $0 != "success" }) == true {
            let low = resultText.lowercased()
            if low.contains("login") || low.contains("api key") || low.contains("authenticat") { throw CLIError.notLoggedIn(resultText) }
            if low.contains("limit") { throw CLIError.usageLimit(resultText) }
            throw CLIError.failed(resultText.isEmpty ? (obj["subtype"] as? String ?? "error") : String(resultText.prefix(300)))
        }
        if let structured = obj["structured_output"], !(structured is NSNull) { return (structured, usage) }
        if let json = Self.extractJSON(resultText) { return (json, usage) }
        throw CLIError.badOutput(String(resultText.prefix(200)))
    }

    /// Finds the JSON object in a reply, tolerating code fences or a sentence around it.
    static func extractJSON(_ text: String) -> Any? {
        if let j = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { return j }
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8))
    }

    // MARK: - Process helpers

    struct Output { var out: String; var err: String; var status: Int32 }

    private static let workDir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("DualSubPlayer-claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func makeProcess(_ exe: String, _ args: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = Self.workDir   // never inside a project
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "ANTHROPIC_API_KEY")       // use the subscription login, not an API key
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        let extra = ["\(NSHomeDirectory())/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        p.environment = env
        return p
    }

    func run(_ exe: String, _ args: [String], stdin: String?, timeout: TimeInterval) throws -> Output {
        let p = makeProcess(exe, args)
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        try p.run()
        if let stdin { inp.fileHandleForWriting.write(Data(stdin.utf8)) }
        try? inp.fileHandleForWriting.close()
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Output(out: String(decoding: o, as: UTF8.self), err: String(decoding: e, as: UTF8.self), status: p.terminationStatus)
    }

    /// Runs the CLI without blocking; cancelling the Swift task terminates the process.
    func runAsync(_ exe: String, _ args: [String], stdin: String, timeout: TimeInterval) async throws -> Output {
        let p = makeProcess(exe, args)
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        let outBuf = DataBox(), errBuf = DataBox()
        out.fileHandleForReading.readabilityHandler = { outBuf.append($0.availableData) }
        err.fileHandleForReading.readabilityHandler = { errBuf.append($0.availableData) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Output, Error>) in
                p.terminationHandler = { proc in
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    outBuf.append(out.fileHandleForReading.readDataToEndOfFile())
                    errBuf.append(err.fileHandleForReading.readDataToEndOfFile())
                    c.resume(returning: Output(out: outBuf.string, err: errBuf.string, status: proc.terminationStatus))
                }
                do {
                    try p.run()
                    DispatchQueue.global().async {
                        inp.fileHandleForWriting.write(Data(stdin.utf8))
                        try? inp.fileHandleForWriting.close()
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
                } catch {
                    c.resume(throwing: CLIError.failed(error.localizedDescription))
                }
            }
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }
}

final class DataBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

/// Deterministic fake responses (DUALSUB_AI_MOCK=1) for testing the UI without an AI call.
enum MockAI {
    static func respond(user: String, schema: [String: Any]) -> (Any, ClaudeClient.Usage) {
        let usage = ClaudeClient.Usage(input: 1200, output: 300, cacheRead: 0, cacheWrite: 0)
        let props = schema["properties"] as? [String: Any] ?? [:]
        if props["translations"] != nil {
            // Echo one translation per "#<index>" in the request.
            let re = try! NSRegularExpression(pattern: "#(\\d+)\t")
            let ids = re.matches(in: user, range: NSRange(user.startIndex..., in: user)).compactMap { m in
                Range(m.range(at: 1), in: user).flatMap { Int(user[$0]) }
            }
            return (["translations": ids.map { ["i": $0, "en": "[AI mock] line \($0)"] }], usage)
        }
        return ([
            "translation": "[mock] Oh no! I forgot to buy the ground meat and daikon!",
            "literal": "[mock] Not good! Ground-meat and daikon buy-NOM forgot-had-PRT.",
            "grammar": [["form": "忘れてた", "meaning": "= 忘れていた (had forgotten), casual contraction of 〜ていた",
                         "notes": "Dropping い from 〜ている/〜ていた is standard in casual speech."]],
            "vocab": [["word": "ひき肉", "reading": "ひきにく", "meaning": "ground meat"]],
        ] as [String: Any], usage)
    }
}

/// Small on-disk cache for AI answers (~/Library/Application Support/DualSubPlayer/<kind>/).
enum AICache {
    static func dir(_ kind: String) -> URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DualSubPlayer/\(kind)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func key(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    static func load(_ kind: String, _ key: String) -> Data? { try? Data(contentsOf: dir(kind).appendingPathComponent(key + ".json")) }
    static func save(_ kind: String, _ key: String, _ data: Data) { try? data.write(to: dir(kind).appendingPathComponent(key + ".json")) }
}
