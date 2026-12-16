import AppKit
import Foundation

struct ExplainState: Equatable {
    var line: String
    var key: String
    var loading = true
    var text = ""            // Markdown, filled in as it streams
    var error: String?
    var fromCache = false
    var timing: AITiming?
    var model = AI.explainModel
}

struct TranslationProgress: Equatable {
    var video: URL
    var done: Int
    var total: Int
    var usage = ClaudeClient.Usage()
    var error: String?
}

// MARK: - Prompts and schemas

enum Prompts {
    static func translateInstructions(title: String) -> String {
        """
        You are an expert Japanese-to-English subtitle translator. The viewer is learning Japanese, \
        watches with the Japanese subtitle shown above your English line, and wants English that is \
        natural and idiomatic but stays faithful to what is actually said, so the two lines can be compared.

        The video is: \(title)

        Rules:
        - Translate every cue you are asked for, one English line per cue index. Never merge or split cues, never skip one.
        - Keep each character's voice: a child's cheeky, deadpan or babyish speech stays childish and cheeky; \
        adults' exasperation, politeness levels and slang come through in English register.
        - Keep jokes, puns and wordplay working in English where possible; if a pun can't survive, keep the meaning \
        and add a very short bracketed gloss only when the joke would otherwise be lost, e.g. [pun on …].
        - Keep names as names (Shinnosuke, Misae, Hiroshi…) and honorific-based nicknames when they carry meaning.
        - Sound effects and song marks (♪ ♬) stay as they are; for cues that are only music write "♪".
        - Where the Japanese cue has two lines (shown as " / "), use a newline between the two English lines.
        - Use the whole script provided as context so references, running gags and who is speaking come out right.
        """
    }

    static let translateSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "translations": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["i": ["type": "integer"], "en": ["type": "string"]],
                    "required": ["i", "en"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["translations"],
        "additionalProperties": false,
    ]

    static let explainInstructions = """
    You are a friendly, precise Japanese teacher. A student watching a Japanese show paused on one subtitle line. \
    Explain it so they understand both what it means and how the grammar produces that meaning. Use the neighbouring \
    lines only as context. Write in English, concisely, in exactly this Markdown format and nothing else:

    **Translation:** a natural English translation
    **Literal:** a word-by-word gloss keeping Japanese order (e.g. ground-meat and daikon buy-NMLZ forgot-had-SFP)

    ## Grammar
    - **exact form as it appears** — what it is and what it means here. Register and nuance (casual, rough, childish, \
    feminine, Kansai, polite), sound changes, common pitfalls.
    (one bullet per grammar point, in order: conjugations, contractions, particles incl. sentence-final ones like わ/ぞ/よ/ね, \
    set phrases; skip trivial points)

    ## Vocabulary
    - **dictionary form** (hiragana reading) — short meaning
    """
}

// MARK: - Episode translation

enum EpisodeTranslation {
    static func outputURL(for video: URL) -> URL {
        video.deletingPathExtension().appendingPathExtension("en.ai.srt")
    }

    static func cueLine(_ i: Int, _ c: Cue) -> String {
        let t = Int(c.start)
        return String(format: "#%d\t%d:%02d\t", i, t / 60, t % 60) + c.text.replacingOccurrences(of: "\n", with: " / ")
    }

    /// Translates all cues of `ja`, `concurrency` chunks at a time, and writes `<video>.en.ai.srt`.
    static func run(video: URL, ja: [Cue], chunkSize: Int = 150, concurrency: Int = 3,
                    progress: @escaping @Sendable (Int, ClaudeClient.Usage) -> Void) async throws -> URL {
        let title = video.deletingPathExtension().lastPathComponent
        let instructions = Prompts.translateInstructions(title: title)
        let script = "Full Japanese script of the episode (cue index, start time, text):\n" +
            ja.enumerated().map { cueLine($0.offset + 1, $0.element) }.joined(separator: "\n")
        let chunks: [Range<Int>] = stride(from: 0, to: ja.count, by: chunkSize).map { $0 ..< min(ja.count, $0 + chunkSize) }
        var results: [Int: String] = [:]
        var usage = ClaudeClient.Usage()

        func request(_ r: Range<Int>) async throws -> ([Int: String], ClaudeClient.Usage) {
            let before = max(0, r.lowerBound - 10) ..< r.lowerBound
            var user = ""
            if !before.isEmpty {
                user += "The cues just before this part (context only, do not translate):\n" +
                    before.map { cueLine($0 + 1, ja[$0]) }.joined(separator: "\n") + "\n\n"
            }
            user += "Translate cues #\(r.lowerBound + 1) to #\(r.upperBound) into English, one entry per cue index:\n" +
                r.map { cueLine($0 + 1, ja[$0]) }.joined(separator: "\n")
            var (json, u) = try await AI.json(instructions: instructions, context: script, user: user, schema: Prompts.translateSchema)
            var map = parse(json, range: r)
            // Retry once for any cue the model skipped.
            let missing = r.filter { map[$0 + 1] == nil }
            if !missing.isEmpty && missing.count < r.count {
                let retry = "Translate these cues into English, one entry per cue index:\n" + missing.map { cueLine($0 + 1, ja[$0]) }.joined(separator: "\n")
                let (j2, u2) = try await AI.json(instructions: instructions, context: script, user: retry, schema: Prompts.translateSchema)
                map.merge(parse(j2, range: r)) { a, _ in a }
                u = u + u2
                json = j2
            }
            return (map, u)
        }

        try await withThrowingTaskGroup(of: ([Int: String], ClaudeClient.Usage).self) { group in
            var next = 0
            func addNext() {
                guard next < chunks.count else { return }
                let r = chunks[next]; next += 1
                group.addTask { try await request(r) }
            }
            for _ in 0..<min(concurrency, chunks.count) { addNext() }
            while let (map, u) = try await group.next() {
                results.merge(map) { a, _ in a }
                usage = usage + u
                progress(results.count, usage)
                addNext()
            }
        }

        // Write SRT with the Japanese cue timings (original file times; the app applies the
        // Japanese timing offset to this track too).
        var srt = ""
        for (k, c) in ja.enumerated() {
            let text = results[k + 1]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            srt += "\(k + 1)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(text.isEmpty ? "…" : text)\n\n"
        }
        let url = outputURL(for: video)
        try srt.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func parse(_ json: Any, range: Range<Int>) -> [Int: String] {
        guard let arr = (json as? [String: Any])?["translations"] as? [[String: Any]] else { return [:] }
        var out: [Int: String] = [:]
        for item in arr {
            guard let i = (item["i"] as? Int) ?? (item["i"] as? NSNumber)?.intValue, let en = item["en"] as? String,
                  range.contains(i - 1) else { continue }
            out[i] = en
        }
        return out
    }

    static func stamp(_ t: Double) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}

// MARK: - Model integration

extension PlayerModel {
    // Copy

    func copyText(_ s: String, label: String) {
        guard !s.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        flash("Copied \(label)")
    }

    /// ⌘C: the selected words, else the current Japanese line, else the English line.
    @discardableResult
    func copyForCommandC() -> Bool {
        if selection != nil, !selectedText.isEmpty { copyText(selectedText, label: "selection"); return true }
        if let ja = jaLine { copyText(ja, label: "Japanese line"); return true }
        if let en = enLine { copyText(en, label: "English line"); return true }
        return false
    }

    // Explain

    /// Context lines around `line` in the Japanese track.
    private func neighbours(of line: String) -> (String, String) {
        guard let cues = tracks[.ja]?.cues, let i = cues.firstIndex(where: { $0.text == line || $0.text.contains(line) }) else { return ("", "") }
        let prev = i > 0 ? cues[i - 1].text : ""
        let next = i + 1 < cues.count ? cues[i + 1].text : ""
        return (prev, next)
    }

    func explainCurrentLine() {
        let line = selection?.line != nil ? (jaLine ?? selection!.line) : (jaLine ?? lastJaLine)
        guard let line, !line.isEmpty else { flash("No Japanese line to explain"); return }
        explain(line: line)
    }

    private func explainRequest(for line: String) -> (key: String, user: String) {
        let (prev, next) = neighbours(of: line)
        let model = AI.explainModel
        let key = AICache.key([line, prev, next, "explain-md-v2", model])
        let user = """
        Previous line: \(prev.isEmpty ? "(none)" : prev.replacingOccurrences(of: "\n", with: " / "))
        LINE TO EXPLAIN: \(line.replacingOccurrences(of: "\n", with: " / "))
        Next line: \(next.isEmpty ? "(none)" : next.replacingOccurrences(of: "\n", with: " / "))
        (From: \(current?.name ?? "a Japanese show"))
        """
        return (key, user)
    }

    static func cachedExplanation(_ key: String) -> String? {
        AICache.load("explain", key).map { String(decoding: $0, as: UTF8.self) }
    }

    func explain(line: String) {
        if isPlaying { player.pause() }
        if vocabState != nil { closeVocab() }
        let (key, user) = explainRequest(for: line)
        if let text = Self.cachedExplanation(key) {
            explainState = ExplainState(line: line, key: key, loading: false, text: text, fromCache: true)
            return
        }
        explainState = ExplainState(line: line, key: key, text: explainPartial[key] ?? "")
        if prefetchKey == key { prefetchKey = nil }   // the prefetch becomes the visible request
        if explainJobs[key] == nil { startExplainJob(key: key, line: line, user: user) }
    }

    /// Runs one streaming Explain request; updates the panel if it shows this line, and caches the answer.
    private func startExplainJob(key: String, line: String, user: String) {
        let model = AI.explainModel
        explainJobs[key] = Task {
            defer { explainJobs[key] = nil; explainPartial[key] = nil }
            do {
                let (text, usage, timing) = try await AI.streamText(instructions: Prompts.explainInstructions, user: user, model: model) { text in
                    Task { @MainActor in
                        guard self.explainJobs[key] != nil else { return }
                        self.explainPartial[key] = text
                        if self.explainState?.key == key { self.explainState?.text = text }
                    }
                }
                AICache.save("explain", key, Data(text.utf8))
                aiUsageTotal = aiUsageTotal + usage
                NSLog("DualSub explain: %@ · %@", timing.summary, usage.summary)
                if explainState?.key == key {
                    explainState = ExplainState(line: line, key: key, loading: false, text: text, timing: timing, model: model)
                }
            } catch is CancellationError {
            } catch {
                if Task.isCancelled { return }
                NSLog("DualSub explain error: %@", error.localizedDescription)
                if explainState?.key == key {
                    explainState?.loading = false
                    explainState?.error = error.localizedDescription
                }
            }
        }
    }

    /// When playback pauses, quietly prepare the explanation of the line on screen (Settings → prefetch).
    func didPause() {
        guard prefetchExplain else { return }
        guard let line = jaLine, !line.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)   // ignore brief pauses (seeking, stepping)
            guard !self.isPlaying, self.jaLine == line else { return }
            let (key, user) = self.explainRequest(for: line)
            guard Self.cachedExplanation(key) == nil, self.explainJobs[key] == nil else { return }
            // Only one prefetch at a time; drop the previous one unless it's now on screen.
            if let old = self.prefetchKey, old != self.explainState?.key { self.explainJobs[old]?.cancel(); self.explainJobs[old] = nil }
            self.prefetchKey = key
            NSLog("DualSub explain: prefetching current line")
            self.startExplainJob(key: key, line: line, user: user)
        }
    }

    func closeExplain() {
        if let key = explainState?.key, key != prefetchKey { explainJobs[key]?.cancel(); explainJobs[key] = nil }
        explainState = nil
    }

    // Translate

    var canTranslate: Bool { current != nil && !(tracks[.ja]?.cues.isEmpty ?? true) && translation == nil }

    func translateEpisode() {
        guard let item = current, let ja = tracks[.ja]?.cues, !ja.isEmpty else {
            flash("This video has no Japanese subtitles to translate"); return
        }
        guard translation == nil else { return }
        translation = TranslationProgress(video: item.url, done: 0, total: ja.count)
        translateTask = Task {
            do {
                let url = try await EpisodeTranslation.run(video: item.url, ja: ja) { done, usage in
                    Task { @MainActor in
                        self.translation?.done = done
                        self.translation?.usage = usage
                    }
                }
                let usage = translation?.usage ?? .init()
                aiUsageTotal = aiUsageTotal + usage
                NSLog("DualSub translate: wrote \(url.lastPathComponent), usage \(usage.summary)")
                translation = nil
                lastTranslationSummary = "Translated \(ja.count) lines · \(usage.summary)"
                refreshSidecars()
                if current?.url == item.url { setSource(.file(url), for: .en) }
                flash("AI translation ready")
            } catch is CancellationError {
                translation = nil
                flash("Translation cancelled")
            } catch {
                translation?.error = error.localizedDescription
            }
        }
    }

    func cancelTranslation() {
        translateTask?.cancel()
        translateTask = nil
        translation = nil
    }

    /// Re-scan the folder so newly written subtitle files show up.
    func refreshSidecars() {
        guard let folder else { return }
        let listing = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        videos = videos.map { VideoItem(url: $0.url, sidecars: SubtitleParser.sidecars(for: $0.url, in: listing)) }
        if let c = current, let updated = videos.first(where: { $0.url == c.url }) { current = updated }
    }
}
