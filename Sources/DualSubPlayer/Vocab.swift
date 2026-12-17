import AppKit
import Foundation

// MARK: - Episode Vocab: the words (15 by default, see `wordCount`) worth learning before watching an episode.
//
// 1. Locally: tokenize every Japanese cue, reduce words to dictionary forms with JMdict
//    (longest match + deinflection), count them, drop function words, very basic words,
//    names and the user's Known words, and keep the ~90 best candidates.
// 2. Claude (sonnet, JSON) picks the top N by importance to this episode × difficulty and
//    writes a short spoiler-free note. Example lines are chosen by cue number from each
//    candidate's real occurrences, so they are never invented.

struct VocabExample: Codable, Equatable, Hashable {
    var ja: String
    var en: String?
    var start: Double          // cue start in subtitle-file time (the Japanese offset is applied when jumping)
    var hit: String? = nil     // grammar examples: the part of the line that shows the pattern
}

struct VocabWord: Codable, Equatable, Identifiable {
    var id: String { word }
    var word: String
    var reading: String
    var meaning: String
    var level: String
    var note: String
    var count: Int
    var examples: [VocabExample]
}

struct VocabResult: Codable, Equatable {
    var video: String
    var title: String
    var words: [VocabWord]
    var created: Date
    var seconds: Double
    var candidates: Int
    var model: String
    var usage: String
    // Grammar section (nil in lists saved before it existed; those are upgraded on open).
    var grammar: [GrammarPoint]?
    var grammarSeconds: Double?
    var grammarUsage: String?
    var grammarModel: String?
    var grammarRequested: Int?
    /// Words asked for (nil in lists saved before the count was a setting: those asked for 10).
    var requested: Int?
}

enum PrepTab: String { case vocab, grammar, all, review }

struct VocabState: Equatable {
    var video: URL
    var phase = "Reading the subtitles…"
    var loading = true
    var started = Date()
    var result: VocabResult?
    var error: String?
    var fromCache = false
    var grammar: [GrammarPoint]?
    var grammarLoading = false
    var grammarStarted = Date()
    var grammarError: String?
    var grammarSeconds: Double?
    var grammarUsage: String?
    var grammarModel: String?
    var grammarRequested: Int?
    var tab: PrepTab = .vocab
    /// Local, no-AI coverage: every word and every grammar pattern found in the episode.
    var allWords: [EpisodeWord]?
    var allPatterns: [PatternHit]?
}

enum EpisodeVocab {
    static var model: String { AI.prepModel }
    static let timeout: TimeInterval = 150
    static let version = "vocab-v1"

    struct Candidate {
        var id: Int
        var headword: String
        var reading: String?
        var glosses: [String]
        var pos: [String]
        var common: Bool
        var forms: Set<String>
        var count = 0
        var cues: [Int] = []          // indices into the Japanese cues (unique, in order)
        var jlpt: Int? { JLPT.level(headword, reading: reading) }
        var score: Double { Double(count) * (common ? 1.0 : 2.2) * (headword.contains(where: isKanji) ? 1.25 : 1.0) }
    }

    // MARK: Known words (persisted)

    static func knownWords() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: "knownWords") ?? []) }
    static func setKnownWords(_ s: Set<String>) { UserDefaults.standard.set(s.sorted(), forKey: "knownWords") }

    // MARK: Cache (~/Library/Application Support/DualSubPlayer/vocab/)

    static func cacheKey(_ video: URL) -> String { AICache.key([video.path, version]) }
    static func cached(_ video: URL) -> VocabResult? {
        guard let d = AICache.load("vocab", cacheKey(video)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(VocabResult.self, from: d)
    }
    static func save(_ r: VocabResult, for video: URL) {
        if ProcessInfo.processInfo.environment["DUALSUB_AI_MOCK"] == "1" { return }   // never cache mock answers
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? enc.encode(r) { AICache.save("vocab", cacheKey(video), d) }
    }

    // MARK: Subtitles for any episode (same choice as the player: Japanese .srt sidecar first, then embedded)

    static func loadSubtitles(for video: URL) -> (ja: [Cue], en: [Cue]?) {
        let listing = (try? FileManager.default.contentsOfDirectory(at: video.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        let side = SubtitleParser.sidecars(for: video, in: listing)
        lazy var embedded = EmbeddedSubtitle.list(video)
        func track(_ l: SubLang) -> [Cue]? {
            let c = side.filter { $0.lang == l }
            let pick = (l == .en ? c.first { $0.url.lastPathComponent.lowercased().hasSuffix(".ai.srt") } : nil)
                ?? c.first { $0.url.pathExtension.lowercased() == (l == .en ? "ass" : "srt") } ?? c.first
            if let pick, let t = try? SubtitleParser.load(url: pick.url, lang: l), !t.cues.isEmpty { return t.cues }
            if let e = embedded.first(where: { $0.lang == l }), let t = try? e.load(from: video), !t.cues.isEmpty { return t.cues }
            return nil
        }
        return (track(.ja) ?? [], track(.en))
    }

    // MARK: Step 1 — local candidates

    static func isKanji(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) || $0.value == 0x3005 }
    }
    static func isJapanese(_ c: Character) -> Bool {
        isKanji(c) || c.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }
    static func isKanaOnly(_ s: String) -> Bool { !s.contains(where: isKanji) }

    /// Parts of speech that are grammar, not vocabulary.
    static let functionPOS: Set<String> = ["prt", "aux", "aux-v", "aux-adj", "conj", "int", "cop", "cop-da", "pn",
                                          "suf", "pref", "ctr", "num", "n-pr", "unc"]

    /// Very basic words a learner already knows (N5-level, pronouns, family terms, the commonest verbs).
    static let basic: Set<String> = Set("""
    する いる ある なる ない 言う 思う 行く 来る 見る 分かる 分る 知る 出る 入る やる 出来る できる くれる もらう 貰う あげる 上げる
    いい 良い よい 好い 無い 為る 居る 有る 在る 成る 云う 見せる 聞く 待つ 帰る 食べる 飲む 会う 持つ 話す 書く 読む 使う 作る 置く
    事 こと 物 もの 人 今 何 なに なん 私 俺 僕 君 お前 俺たち 私たち 僕たち 俺達 私達 僕達 皆さん 人たち あなた 貴方 彼 彼女 自分 時 とき 所 ところ 方 中 前 後 上 下 外 日 今日 明日
    昨日 毎日 本当 ほんと 大丈夫 ちょっと 一寸 もう まだ また そう こう どう ここ そこ あそこ これ それ あれ この その あの どこ 誰
    何故 なぜ 一 二 三 一つ 二つ 早く 早い 速い 大きい 小さい 多い 少ない 少し 全部 皆 みんな 母 父 お母さん 母さん お父さん 父さん
    ママ パパ 兄 姉 弟 妹 子 子供 家 うち 様 さん ちゃん 君 くん 奴 やつ 先 次 今度 皆さん 一緒 一番 本 気 手 目 顔 声 名前 話
    大好き 好き 嫌い 欲しい 怖い 悪い 楽しい 面白い 新しい 古い 高い 安い 長い 短い 強い 弱い 凄い すごい 駄目 だめ 違う 終わる
    始める 始まる 分ける 開ける 閉める 止める 止まる 走る 歩く 呼ぶ 見える 聞こえる 生きる 死ぬ 寝る 起きる 着る 出す 入れる 取る
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Subtitle text without speaker labels like （兵士２） or (男性) and line breaks.
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "[（(][^）)]{1,12}[）)]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func candidates(ja: [Cue], known: Set<String>, limit: Int = 90, includeBasic: Bool = LearnerLevel.current == .beginner,
                           hideEasy: Bool = true) -> [Candidate] {
        let level = LearnerLevel.current
        guard let dict = Optional(JMDict.shared), dict.isAvailable else { return [] }
        var byID: [Int: Candidate] = [:]
        for (ci, cue) in ja.enumerated() {
            let line = clean(cue.text)
            let chars = Array(line)
            var covered = 0
            for tok in JMDict.tokenize(line) where tok.isWord {
                guard tok.offset >= covered, tok.text.contains(where: isJapanese) else { continue }
                let (len, results) = dict.scan(String(chars[tok.offset...]), includeShorter: false)
                guard len > 0, let r = results.first else { continue }
                covered = tok.offset + len
                let e = r.entry
                var head = r.headword
                if e.pos.allSatisfy({ functionPOS.contains($0) }) { continue }
                // Kana text read as a rare kanji word (える→得る, かめ→甕) is almost always a mis-split.
                let surface = r.matched, usuallyKana = e.senses.first?.m?.contains("uk") == true
                if !surface.contains(where: isKanji), !e.kanji.isEmpty, !usuallyKana { continue }
                // Set phrases built on basic words (何を…, 此処に, もう少しで) are grammar, not vocab.
                if e.pos.allSatisfy({ $0 == "exp" || functionPOS.contains($0) }), head.filter(isKanji).count <= 1 { continue }
                // Show kana-written words in kana (うさぎ, not 兎).
                if !surface.contains(where: isKanji), usuallyKana { head = r.term }
                let forms = Set(e.kanji + e.kana)
                if !includeBasic, !basic.isDisjoint(with: [head, r.term]) { continue }
                if !known.isDisjoint(with: forms) { continue }
                if hideEasy, !includeBasic, level.isEasy(JLPT.level(head, reading: r.reading)) { continue }   // below the learner's level
                if len == 1 && isKanaOnly(head) { continue }
                if !includeBasic, e.common && isKanaOnly(head) && head.count <= 3 { continue }   // ほら, よし, だめ…
                var c = byID[e.id] ?? Candidate(id: e.id, headword: head, reading: r.reading,
                                                glosses: Array((e.senses.first?.g ?? []).prefix(3)) + (e.senses.dropFirst().first?.g.prefix(1) ?? []),
                                                pos: e.pos, common: e.common, forms: forms)
                c.count += 1
                if c.cues.last != ci { c.cues.append(ci) }
                byID[e.id] = c
            }
        }
        return byID.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }.prefix(limit).map { $0 }
    }

    // MARK: Step 2 — Claude picks the top N

    /// How many words Episode Prep lists (Settings or the panel's menu; 5–30, default 20).
    static var wordCount: Int {
        get { let n = UserDefaults.standard.integer(forKey: "prepWords"); return n == 0 ? 20 : min(30, max(5, n)) }
        set { UserDefaults.standard.set(min(30, max(5, newValue)), forKey: "prepWords") }
    }
    static let wordCountChoices = [5, 10, 15, 20, 25, 30]

    static func instructions(count n: Int) -> String {
        instructionsTemplate.replacingOccurrences(of: "{N}", with: "\(n)")
            .replacingOccurrences(of: "{LEVEL}", with: LearnerLevel.current.promptDescription)
    }

    private static let instructionsTemplate = """
    You are an experienced Japanese teacher. A learner ({LEVEL}, still building vocabulary) \
    is about to watch the episode below with Japanese subtitles and wants a short reading list first: the {N} words that \
    will most help them follow THIS episode.

    You get the episode's full Japanese script (cue number, time, text) and a list of candidate words found in it \
    (dictionary form, reading, how often it appears, whether JMdict marks it common, dictionary glosses, the cues it appears in).

    Pick exactly {N} candidates, ranked best first, by combining:
    - importance to understanding this episode's story, themes, setting or running jokes (words that recur, carry key \
    scenes or name central concepts beat incidental ones), and
    - difficulty: skip words a learner at this level almost certainly knows; prefer words they would likely miss by ear.
    Never pick character names or plain grammar words.

    For each pick write:
    - meaning: a short English meaning AS USED IN THIS EPISODE (not the whole dictionary entry).
    - level: one of N5, N4, N3, N2, N1, or "slang", "dialect", "archaic", "jargon" when that fits better.
    - note: one short line on why it matters for watching, WITHOUT spoilers: no deaths, twists, outcomes or reveals — \
    say what kind of scene or topic it comes up in, or a usage tip.
    - examples: 1 or 2 cue numbers taken ONLY from that candidate's cue list, choosing short lines that show the meaning \
    clearly and give away as little of the plot as possible.
    """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "words": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "candidate": ["type": "integer"],
                        "word": ["type": "string"],
                        "reading": ["type": "string"],
                        "meaning": ["type": "string"],
                        "level": ["type": "string"],
                        "note": ["type": "string"],
                        "examples": ["type": "array", "items": ["type": "integer"]],
                    ],
                    "required": ["candidate", "word", "reading", "meaning", "level", "note", "examples"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["words"],
        "additionalProperties": false,
    ]

    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// The English cue that overlaps a Japanese cue the most.
    static func english(for cue: Cue, in en: [Cue]?) -> String? {
        guard let en else { return nil }
        // Best overlap relative to the longer of the two cues, so long on-screen signs lose to dialogue.
        var best: (Double, Cue)?
        for c in en where c.end > cue.start - 1 && c.start < cue.end + 1 {
            let overlap = min(c.end, cue.end) - max(c.start, cue.start)
            let score = overlap / max(0.1, max(c.end - c.start, cue.end - cue.start))
            if overlap > 0, score > (best?.0 ?? 0) { best = (score, c) }
        }
        return best?.1.text.replacingOccurrences(of: "\n", with: " ")
    }

    static func run(video: URL, ja: [Cue], en: [Cue]?, known: Set<String>, model: String = AI.prepModel,
                    count: Int = EpisodeVocab.wordCount, phase: @escaping @Sendable (String) -> Void) async throws -> VocabResult {
        let t0 = Date()
        let title = video.deletingPathExtension().lastPathComponent
        guard !ja.isEmpty else { throw Failure(message: "This episode has no Japanese subtitles.") }
        guard JMDict.shared.isAvailable else { throw Failure(message: "The Japanese dictionary is missing from the app.") }
        var cands = candidates(ja: ja, known: known, limit: max(90, count * 6))
        // A small pool is no reason to fail: relax the filters (basic words back in), then use whatever there is.
        if cands.count < count { cands = candidates(ja: ja, known: known, limit: max(90, count * 6), includeBasic: true) }
        let lines = ja.filter { clean($0.text).contains(where: isJapanese) }.count
        if cands.isEmpty {
            let msg = "Found no dictionary words in \(ja.count) Japanese subtitle lines (\(lines) with Japanese text)."
            Diagnostics.note("vocab: \(msg) video=\(video.lastPathComponent) known=\(known.count) level=\(LearnerLevel.current.rawValue)")
            throw Failure(message: msg)
        }
        let pick = min(count, cands.count)
        phase("Found \(cands.count) candidate words in \(ja.count) lines · asking Claude (\(model))…")

        let script = "Episode: \(title)\nFull Japanese script (cue number, time, text):\n" +
            ja.enumerated().map { EpisodeTranslation.cueLine($0.offset + 1, $0.element) }.joined(separator: "\n")
        let list = cands.enumerated().map { (i: Int, c: Candidate) -> String in
            let reading: String = c.reading.map { " (\($0))" } ?? ""
            let level: String = c.jlpt.map { " | JLPT N\($0)" } ?? ""
            let cues: String = c.cues.prefix(8).map { "#\($0 + 1)" }.joined(separator: " ")
            return "C\(i + 1) | \(c.headword)\(reading) | ×\(c.count) | \(c.common ? "common" : "less common")\(level) | \(c.glosses.joined(separator: "; ")) | cues \(cues)"
        }.joined(separator: "\n")
        let user = "Candidates (use the C number as `candidate`; `examples` are cue numbers from that candidate's list):\n" + list +
            (known.isEmpty ? "" : "\n\nThe learner already marked these as known; never pick them: " + known.sorted().prefix(300).joined(separator: "、"))

        let json: Any, usage: ClaudeClient.Usage
        do {
            (json, usage) = try await AI.json(instructions: instructions(count: pick), context: script, user: user, schema: schema,
                                              effort: "low", model: model, timeout: timeout)
        } catch {
            if Date().timeIntervalSince(t0) >= timeout - 2 { throw Failure(message: "Claude took longer than \(Int(timeout)) s. Try again.") }
            throw error
        }
        guard let items = (json as? [String: Any])?["words"] as? [[String: Any]] else { throw Failure(message: "Claude's answer had no word list.") }

        var words: [VocabWord] = []
        var used = Set<Int>()
        for item in items {
            guard let n = (item["candidate"] as? Int) ?? (item["candidate"] as? NSNumber)?.intValue,
                  cands.indices.contains(n - 1), used.insert(n).inserted else { continue }
            let c = cands[n - 1]
            let asked = ((item["examples"] as? [Any]) ?? []).compactMap { ($0 as? Int) ?? ($0 as? NSNumber)?.intValue }.map { $0 - 1 }
            var picks = asked.filter { c.cues.contains($0) }
            if picks.isEmpty { picks = Array(c.cues.prefix(1)) }
            let examples = picks.prefix(2).map { i in
                VocabExample(ja: clean(ja[i].text), en: english(for: ja[i], in: en), start: ja[i].start)
            }
            let s = { (k: String) in (item[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let word = c.forms.contains(s("word")) ? s("word") : c.headword
            let reading = s("reading").isEmpty ? (c.reading ?? "") : s("reading")
            words.append(VocabWord(word: word, reading: reading == word ? "" : reading,
                                   meaning: s("meaning").isEmpty ? c.glosses.first ?? "" : s("meaning"),
                                   level: s("level"), note: s("note"), count: c.count, examples: examples))
            if words.count == pick { break }
        }
        guard !words.isEmpty else { throw Failure(message: "Claude didn't return usable words. Try again.") }
        return VocabResult(video: video.path, title: title, words: words, created: Date(),
                           seconds: Date().timeIntervalSince(t0), candidates: cands.count, model: model, usage: usage.summary,
                           requested: count)
    }

    // MARK: Export

    static func timestamp(_ t: Double) -> String { let s = Int(t); return String(format: "%d:%02d", s / 60, s % 60) }

    static func markdown(_ r: VocabResult) -> String {
        var md = "# Episode vocab: \(r.title)\n\n"
        for (i, w) in r.words.enumerated() {
            md += "\(i + 1). **\(w.word)**" + (w.reading.isEmpty ? "" : " (\(w.reading))") + " — \(w.meaning)"
            md += w.level.isEmpty ? "\n" : "  `\(w.level)`\n"
            if !w.note.isEmpty { md += "   - \(w.note)\n" }
            for e in w.examples {
                md += "   - [\(timestamp(e.start))] \(e.ja)" + (e.en.map { " — \($0)" } ?? "") + "\n"
            }
        }
        if let g = r.grammar, !g.isEmpty {
            md += "\n## Grammar\n\n"
            for (i, p) in g.enumerated() {
                md += "\(i + 1). **\(p.pattern)**" + (p.register.isEmpty ? "" : "  `\(p.register)`") + "\n"
                md += "   - \(p.meaning)\n"
                if !p.formation.isEmpty { md += "   - Form: \(p.formation)\n" }
                for e in p.examples {
                    md += "   - [\(timestamp(e.start))] \(e.ja)" + (e.en.map { " — \($0)" } ?? "") + "\n"
                }
            }
        }
        return md
    }
}

// MARK: - Model integration

extension PlayerModel {
    var hasJapaneseSubs: Bool { !(tracks[.ja]?.cues.isEmpty ?? true) }

    func toggleVocab() { vocabState == nil ? openVocab() : closeVocab() }

    /// Opens Episode Prep on a given tab (e.g. back from an Explain started in the Grammar tab).
    func openVocab(tab: PrepTab) { openVocab(); vocabState?.tab = tab }

    func openVocab(regenerate: Bool = false) {
        guard let item = current else { flash("Open an episode first"); return }
        guard let ja = tracks[.ja]?.cues, !ja.isEmpty else { flash("This episode has no Japanese subtitles"); return }
        if isPlaying { player.pause() }
        if explainState != nil { closeExplain() }
        let en = tracks[.en]?.cues, url = item.url
        let tab = vocabState?.tab ?? (lastPrepTab == .review && lookedUp.isEmpty ? .vocab : lastPrepTab)
        if !regenerate, let r = EpisodeVocab.cached(url) {
            vocabState = VocabState(video: url, loading: false, result: r, fromCache: true, grammar: r.grammar,
                                    grammarSeconds: r.grammarSeconds, grammarUsage: r.grammarUsage,
                                    grammarModel: r.grammarModel ?? (r.grammar == nil ? nil : r.model),
                                    grammarRequested: r.grammarRequested)
            vocabState?.tab = tab
            if r.grammar == nil { startGrammar(url: url, ja: ja, en: en) }   // upgrade a vocab-only list
            startCoverage(url: url, ja: ja, en: en)
            return
        }
        vocabTask?.cancel()
        vocabState = VocabState(video: url)
        vocabState?.tab = tab
        let known = knownWords
        vocabTask = Task {
            do {
                let r = try await Task.detached(priority: .userInitiated) {
                    try await EpisodeVocab.run(video: url, ja: ja, en: en, known: known) { p in
                        Task { @MainActor in if self.vocabState?.video == url, self.vocabState?.loading == true { self.vocabState?.phase = p } }
                    }
                }.value
                NSLog("DualSub vocab: %d words in %.1fs · %@", r.words.count, r.seconds, r.usage)
                guard vocabState?.video == url else { return }
                vocabState?.loading = false
                vocabState?.result = r
                savePrep()
            } catch is CancellationError {
            } catch {
                if Task.isCancelled { return }
                Diagnostics.note("vocab error: \(error.localizedDescription) video=\(url.lastPathComponent)")
                if vocabState?.video == url { vocabState?.loading = false; vocabState?.error = error.localizedDescription }
            }
        }
        startGrammar(url: url, ja: ja, en: en)
        startCoverage(url: url, ja: ja, en: en)
    }

    /// Builds the All words list and every grammar pattern (local, about a second) in the background.
    private func startCoverage(url: URL, ja: [Cue], en: [Cue]?) {
        Task {
            let (w, p) = await Task.detached(priority: .userInitiated) {
                (EpisodeCoverage.words(ja: ja, en: en), EpisodeCoverage.patterns(ja: ja, en: en))
            }.value
            guard vocabState?.video == url else { return }
            vocabState?.allWords = w
            vocabState?.allPatterns = p
        }
    }

    func regenerateGrammar() {
        guard let st = vocabState, let ja = tracks[.ja]?.cues, current?.url == st.video else { return }
        startGrammar(url: st.video, ja: ja, en: tracks[.en]?.cues)
    }

    private func startGrammar(url: URL, ja: [Cue], en: [Cue]?) {
        grammarTask?.cancel()
        vocabState?.grammarLoading = true
        vocabState?.grammarError = nil
        vocabState?.grammarStarted = Date()
        let known = knownGrammar
        grammarTask = Task {
            do {
                let g = try await Task.detached(priority: .userInitiated) {
                    try await EpisodeGrammar.run(video: url, ja: ja, en: en, known: known)
                }.value
                NSLog("DualSub grammar: %d points in %.1fs · %@", g.points.count, g.seconds, g.usage)
                guard vocabState?.video == url else { return }
                vocabState?.grammarLoading = false
                vocabState?.grammar = g.points
                vocabState?.grammarSeconds = g.seconds
                vocabState?.grammarUsage = g.usage
                vocabState?.grammarModel = g.model
                vocabState?.grammarRequested = g.requested
                savePrep()
            } catch is CancellationError {
            } catch {
                if Task.isCancelled { return }
                Diagnostics.note("grammar error: \(error.localizedDescription) video=\(url.lastPathComponent)")
                if vocabState?.video == url { vocabState?.grammarLoading = false; vocabState?.grammarError = error.localizedDescription }
            }
        }
    }

    /// Saves vocab + grammar together once the vocab list exists.
    private func savePrep() {
        guard let st = vocabState, var r = st.result else { return }
        r.grammar = st.grammar ?? r.grammar
        r.grammarSeconds = st.grammarSeconds ?? r.grammarSeconds
        r.grammarUsage = st.grammarUsage ?? r.grammarUsage
        r.grammarModel = st.grammarModel ?? r.grammarModel
        r.grammarRequested = st.grammarRequested ?? r.grammarRequested
        vocabState?.result = r
        EpisodeVocab.save(r, for: st.video)
    }

    func closeVocab() {
        if let t = vocabState?.tab { lastPrepTab = t }
        vocabTask?.cancel(); vocabTask = nil
        grammarTask?.cancel(); grammarTask = nil
        vocabState = nil
    }

    func markGrammarKnown(_ p: String, _ known: Bool) {
        if known { knownGrammar.insert(p) } else { knownGrammar.remove(p) }
        EpisodeGrammar.setKnownGrammar(knownGrammar)
        if known { flash("Added \(p) to known grammar") }
    }

    func markKnown(_ word: String) {
        knownWords.insert(word)
        EpisodeVocab.setKnownWords(knownWords)
        flash("Added \(word) to known words")
    }

    func unmarkKnown(_ word: String) {
        knownWords.remove(word)
        EpisodeVocab.setKnownWords(knownWords)
    }

    func jump(to example: VocabExample) {
        seek(to: max(0, example.start + Double(jaOffsetMs) / 1000 - 0.3))
    }

    /// Settings → "Prepare vocab for the next episode": builds it quietly in the background.
    func prepareVocabForNext(after item: VideoItem) {
        guard prepareVocabNext, let i = videos.firstIndex(of: item), videos.indices.contains(i + 1) else { return }
        let next = videos[i + 1].url
        guard EpisodeVocab.cached(next) == nil else { return }
        let known = knownWords, knownG = knownGrammar
        Task.detached(priority: .utility) {
            let (ja, en) = EpisodeVocab.loadSubtitles(for: next)
            guard !ja.isEmpty else { return }
            do {
                async let g = try? EpisodeGrammar.run(video: next, ja: ja, en: en, known: knownG)
                var r = try await EpisodeVocab.run(video: next, ja: ja, en: en, known: known) { _ in }
                if let g = await g { r.grammar = g.points; r.grammarSeconds = g.seconds; r.grammarUsage = g.usage; r.grammarModel = g.model; r.grammarRequested = g.requested }
                EpisodeVocab.save(r, for: next)
                NSLog("DualSub vocab: prepared next episode (%.1fs)", r.seconds)
            } catch { NSLog("DualSub vocab (next episode) error: %@", error.localizedDescription) }
        }
    }
}
