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
                     effort: String = "medium", model: String = "opus", timeout: TimeInterval = 900) async throws -> (Any, ClaudeClient.Usage) {
        if ProcessInfo.processInfo.environment["DUALSUB_AI_MOCK"] == "1" { return MockAI.respond(user: user, schema: schema) }
        switch backend {
        case .claudeCode:
            return try await ClaudeCodeCLI.shared.json(instructions: instructions, context: context, user: user, schema: schema, effort: effort,
                                                      model: model, timeout: timeout)
        case .api:
            var system: [[String: Any]] = [["type": "text", "text": instructions]]
            if let context { system.append(["type": "text", "text": context]) }
            system[system.count - 1]["cache_control"] = ["type": "ephemeral"]
            return try await ClaudeClient.shared.json(system: system, user: user, schema: schema, effort: effort, model: apiModel(model))
        }
    }

    /// Model used for Explain ("sonnet" by default: first words in ~2 s; "opus" is slower but deeper).
    static var explainModel: String { UserDefaults.standard.string(forKey: "explainModel") ?? "sonnet" }
    /// Model used for Episode Prep (vocab and grammar lists).
    static var prepModel: String {
        get { UserDefaults.standard.string(forKey: "prepModel") ?? "sonnet" }
        set { UserDefaults.standard.set(newValue, forKey: "prepModel") }
    }

    /// The models users can pick: short name (Claude Code `--model`), label, and the speed / quality trade-off.
    static let models: [(id: String, label: String, note: String)] = [
        ("sonnet", "Sonnet", "fast, recommended"),
        ("opus", "Opus", "slowest, most thorough"),
        ("haiku", "Haiku", "fastest, less precise"),
    ]
    static func label(_ model: String) -> String { models.first { $0.id == model }?.label ?? model.capitalized }

    /// API model ID for a short name.
    static func apiModel(_ model: String) -> String {
        ["opus": "claude-opus-5-5", "haiku": "claude-haiku-5-5", "sonnet": "claude-sonnet-5-5"][model] ?? model
    }

    /// Streams a plain-text (Markdown) answer. `onText` gets the whole text so far.
    static func streamText(instructions: String, user: String, model: String, effort: String = "low", timeout: TimeInterval = 90,
                           onText: @escaping @Sendable (String) -> Void) async throws -> (String, ClaudeClient.Usage, AITiming) {
        let t0 = Date()
        if ProcessInfo.processInfo.environment["DUALSUB_AI_MOCK"] == "1" {
            let text = MockAI.explainMarkdown
            onText(text)
            return (text, ClaudeClient.Usage(input: 1000, output: 300, cacheRead: 0, cacheWrite: 0), AITiming(firstText: 0, total: 0))
        }
        switch backend {
        case .claudeCode:
            return try await ClaudeCodeCLI.shared.stream(system: instructions, user: user, model: model, effort: effort, timeout: timeout, onText: onText)
        case .api:
            let (text, usage) = try await ClaudeClient.shared.text(system: instructions, user: user, model: apiModel(model), effort: effort)
            onText(text)
            let dt = Date().timeIntervalSince(t0)
            return (text, usage, AITiming(firstText: dt, total: dt))
        }
    }

    static func statusDescription() -> String {
        switch backend {
        case .claudeCode: return ClaudeCodeCLI.shared.statusDescription()
        case .api: return "Credentials: " + ClaudeClient.shared.credentialSource()
        }
    }
}

struct AITiming: Equatable {
    var launch: Double = 0      // process started → CLI ready (init event)
    var firstText: Double? = nil
    var total: Double = 0
    var summary: String {
        var parts: [String] = []
        if let f = firstText { parts.append(String(format: "first words %.1f s", f)) }
        parts.append(String(format: "done %.1f s", total))
        return parts.joined(separator: " · ")
    }
}

/// Runs the official Claude Code CLI in headless mode (`claude -p`), so requests use the
/// user's own Claude subscription login. The app never reads Claude Code's credentials.
final class ClaudeCodeCLI: @unchecked Sendable {
    static let shared = ClaudeCodeCLI()

    enum CLIError: LocalizedError {
        case notInstalled, notLoggedIn(String), usageLimit(String), failed(String), badOutput(String), timedOut(Int)
        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Claude Code isn't installed. Install it (https://claude.com/claude-code), then run `claude` once in Terminal to sign in with your Claude account. Or choose the Anthropic API in Settings."
            case .notLoggedIn(let m): return "Claude Code isn't signed in (\(m)). Run `claude` in Terminal and use /login."
            case .usageLimit(let m): return "Your Claude plan's usage limit is reached: \(m)"
            case .failed(let m): return "Claude Code failed: \(m)"
            case .badOutput(let m): return "Unexpected output from Claude Code: \(m)"
            case .timedOut(let s): return "Claude didn't answer within \(s) seconds, so I stopped waiting. Check your connection or your plan's usage, then try again."
            }
        }
    }

    private var helpText: String?
    private let lock = NSLock()

    private var foundExecutable: String?

    /// Finds `claude` once per launch and loads `--help`, so the first Explain doesn't pay for it.
    func warmUp() {
        guard let exe = executable() else { return }
        _ = supports("--tools", exe: exe)
    }

    func executable() -> String? {
        if let p = UserDefaults.standard.string(forKey: "claudePath"), !p.isEmpty, FileManager.default.isExecutableFile(atPath: p) { return p }
        if let p = lock.withLock({ foundExecutable }), FileManager.default.isExecutableFile(atPath: p) { return p }
        let p = searchExecutable()
        lock.withLock { foundExecutable = p }
        return p
    }

    private func searchExecutable() -> String? {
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
        // The Claude desktop app bundles Claude Code (signed in with the same Claude account):
        // ~/Library/Application Support/Claude/claude-code/<version>/<build>/claude.app/Contents/MacOS/claude
        return Self.bundledClaudeCode()
    }

    static func bundledClaudeCode() -> String? {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Claude/claude-code")
        let versions = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { $0.first?.isNumber == true }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for v in versions {
            let vdir = root.appendingPathComponent(v)
            for build in (try? fm.contentsOfDirectory(atPath: vdir.path)) ?? [] {
                let exe = vdir.appendingPathComponent(build).appendingPathComponent("claude.app/Contents/MacOS/claude").path
                if fm.isExecutableFile(atPath: exe) { return exe }
            }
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

    func json(instructions: String, context: String?, user: String, schema: [String: Any], effort: String,
              model: String = "opus", timeout: TimeInterval = 900) async throws -> (Any, ClaudeClient.Usage) {
        guard let exe = executable() else { throw CLIError.notInstalled }
        let schemaData = try JSONSerialization.data(withJSONObject: schema)
        let schemaString = String(decoding: schemaData, as: UTF8.self)
        var args = ["-p", "--output-format", "json", "--model", model]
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

        let result = try await runAsync(exe, args, stdin: prompt, timeout: timeout)
        return try parse(result.out, stderr: result.err, status: result.status)
    }

    /// Headless call with `--output-format stream-json --include-partial-messages`, so text shows up as it is written.
    func stream(system: String, user: String, model: String, effort: String, timeout: TimeInterval,
                onText: @escaping @Sendable (String) -> Void) async throws -> (String, ClaudeClient.Usage, AITiming) {
        guard let exe = executable() else { throw CLIError.notInstalled }
        var args = ["-p", "--output-format", "stream-json", "--verbose", "--model", model, "--system-prompt", system]
        if supports("--include-partial-messages", exe: exe) { args.append("--include-partial-messages") }
        if supports("--tools", exe: exe) { args += ["--tools", ""] }
        if supports("--no-session-persistence", exe: exe) { args.append("--no-session-persistence") }
        if supports("--strict-mcp-config", exe: exe) { args.append("--strict-mcp-config") }
        if supports("--setting-sources", exe: exe) { args += ["--setting-sources", ""] }   // no user/project settings, hooks or CLAUDE.md
        if supports("--disable-slash-commands", exe: exe) { args.append("--disable-slash-commands") }
        if supports("--effort", exe: exe) { args += ["--effort", effort] }

        let t0 = Date()
        let state = StreamState()
        let p = makeProcess(exe, args)
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        let errBuf = DataBox()
        out.fileHandleForReading.readabilityHandler = { h in
            for line in state.feed(h.availableData) {
                guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if let text = state.handle(obj, elapsed: Date().timeIntervalSince(t0)) { onText(text) }
            }
        }
        err.fileHandleForReading.readabilityHandler = { errBuf.append($0.availableData) }

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Int32, Error>) in
                p.terminationHandler = { proc in
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    let rest = out.fileHandleForReading.readDataToEndOfFile()
                    for line in state.feed(rest + Data("\n".utf8)) {
                        if let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                            if let text = state.handle(obj, elapsed: Date().timeIntervalSince(t0)) { onText(text) }
                        }
                    }
                    errBuf.append(err.fileHandleForReading.readDataToEndOfFile())
                    c.resume(returning: proc.terminationStatus)
                }
                do {
                    try p.run()
                    DispatchQueue.global().async {
                        inp.fileHandleForWriting.write(Data(user.utf8))
                        try? inp.fileHandleForWriting.close()
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                        if p.isRunning { state.markTimedOut(); p.terminate() }
                    }
                } catch {
                    c.resume(throwing: CLIError.failed(error.localizedDescription))
                }
            }
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
        try Task.checkCancellation()
        let snap = state.snapshot()
        var timing = snap.timing
        timing.total = Date().timeIntervalSince(t0)
        NSLog("DualSub explain timing: model=%@ ready=%.2fs firstText=%@ total=%.2fs exit=%d", model, timing.launch,
              timing.firstText.map { String(format: "%.2fs", $0) } ?? "-", timing.total, status)
        if snap.timedOut { throw CLIError.timedOut(Int(timeout)) }
        if let result = snap.result {
            if let e = Self.error(fromResult: result) { throw e }
            let text = snap.text.isEmpty ? (result["result"] as? String ?? "") : snap.text
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw CLIError.badOutput("empty answer") }
            return (text, Self.usage(from: result), timing)
        }
        let msg = (errBuf.string + "\n" + snap.raw).trimmingCharacters(in: .whitespacesAndNewlines)
        NSLog("DualSub explain failed: exit=%d stderr=%@", status, String(msg.prefix(500)))
        if msg.localizedCaseInsensitiveContains("login") || msg.localizedCaseInsensitiveContains("auth") { throw CLIError.notLoggedIn(String(msg.prefix(200))) }
        throw CLIError.failed("exit status \(status)" + (msg.isEmpty ? "" : ": " + String(msg.prefix(300))))
    }

    static func usage(from obj: [String: Any]) -> ClaudeClient.Usage {
        var usage = ClaudeClient.Usage()
        if let u = obj["usage"] as? [String: Any] {
            usage.input = u["input_tokens"] as? Int ?? 0
            usage.output = u["output_tokens"] as? Int ?? 0
            usage.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
            usage.cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
        }
        return usage
    }

    /// The error a `result` event reports (`is_error` / non-success `subtype`), if any.
    static func error(fromResult obj: [String: Any]) -> CLIError? {
        let resultText = obj["result"] as? String ?? ""
        guard obj["is_error"] as? Bool == true || (obj["subtype"] as? String).map({ $0 != "success" }) == true else { return nil }
        let low = resultText.lowercased()
        if low.contains("login") || low.contains("api key") || low.contains("authenticat") { return .notLoggedIn(resultText) }
        if low.contains("limit") { return .usageLimit(resultText) }
        return .failed(resultText.isEmpty ? (obj["subtype"] as? String ?? "error") : String(resultText.prefix(300)))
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
        // Use the subscription login, not an API key, and don't inherit settings meant for
        // another Claude Code process (e.g. when DualSub was started from a Claude Code session).
        for k in env.keys where k.hasPrefix("ANTHROPIC_") || k.hasPrefix("CLAUDE") { env.removeValue(forKey: k) }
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

/// Collects stream-json events from the CLI (called from pipe callbacks, so it locks).
final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var text = ""
    private var sawDeltas = false
    private var result: [String: Any]?
    private var timing = AITiming()
    private var timedOut = false
    private var raw = ""

    func feed(_ d: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        pending.append(d)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            pending = Data(pending[(nl + 1)...])
            if !line.isEmpty { lines.append(Data(line)) }
        }
        return lines
    }

    /// Returns the full text so far when this event added text.
    func handle(_ obj: [String: Any], elapsed: Double) -> String? {
        lock.lock(); defer { lock.unlock() }
        switch obj["type"] as? String {
        case "system":
            if obj["subtype"] as? String == "init", timing.launch == 0 { timing.launch = elapsed }
        case "stream_event":
            guard let ev = obj["event"] as? [String: Any], ev["type"] as? String == "content_block_delta",
                  let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let t = delta["text"] as? String else { return nil }
            sawDeltas = true
            if timing.firstText == nil { timing.firstText = elapsed }
            text += t
            return text
        case "assistant":
            // Whole message (older CLIs without partial messages).
            guard !sawDeltas, let msg = obj["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return nil }
            let t = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            guard !t.isEmpty else { return nil }
            if timing.firstText == nil { timing.firstText = elapsed }
            text += t
            return text
        case "result":
            result = obj
        default:
            if raw.count < 2000, let d = try? JSONSerialization.data(withJSONObject: obj) { raw += String(decoding: d, as: UTF8.self) + "\n" }
        }
        return nil
    }

    func markTimedOut() { lock.withLock { timedOut = true } }

    func snapshot() -> (text: String, result: [String: Any]?, timing: AITiming, timedOut: Bool, raw: String) {
        lock.lock(); defer { lock.unlock() }
        return (text, result, timing, timedOut, raw)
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
    static let explainMarkdown = """
    **Translation:** [mock] Oh no! I forgot to buy the ground meat and daikon!
    **Literal:** [mock] not-good! ground-meat and daikon buy-NMLZ forgot-had-SFP

    ## Grammar
    - **忘れてた** — = 忘れていた, casual contraction of 〜ていた ("had forgotten"). Dropping い is standard in casual speech.
    - **わ** — sentence-final particle; soft, feminine-sounding emphasis here.

    ## Vocabulary
    - **ひき肉** (ひきにく) — ground meat
    """
    static func respond(user: String, schema: [String: Any]) -> (Any, ClaudeClient.Usage) {
        let usage = ClaudeClient.Usage(input: 1200, output: 300, cacheRead: 0, cacheWrite: 0)
        let props = schema["properties"] as? [String: Any] ?? [:]
        if props["points"] != nil {
            return (["points": [["pattern": "〜ちゃう", "meaning": "[mock] finish / regret", "register": "casual",
                                 "formation": "て-form + しまう", "examples": [["cue": 2, "hit": ""], ["cue": 3, "hit": ""]]]]], usage)
        }
        if props["words"] != nil {
            return (["words": (1...EpisodeVocab.wordCount).map { ["candidate": $0, "word": "", "reading": "", "meaning": "[mock] meaning \($0)",
                                              "level": "N3", "note": "[mock] note", "examples": [Int]()] as [String: Any] }], usage)
        }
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
