import Foundation

// MARK: - Episode grammar: the grammar patterns most worth knowing before watching (10 by default).
//
// A local pre-scan counts ~40 common conversational patterns (contractions, rough/childish speech,
// conditionals, sentence-final particles…) and lists the cues they occur in; Claude (sonnet) picks
// and explains the most useful ones. Examples are cue numbers checked against the real subtitles.

struct GrammarPoint: Codable, Equatable, Identifiable {
    var id: String { pattern }
    var pattern: String
    var meaning: String
    var register: String
    var formation: String
    var count: Int
    var examples: [VocabExample]
}

enum EpisodeGrammar {
    static var model: String { AI.prepModel }

    /// (label, regex) hints for the pre-scan; counts only guide Claude, which reads the whole script.
    static let patterns: [(String, String)] = [
        ("〜てる / 〜てた (casual 〜ている / 〜ていた)", "[てで](る|た|ます|ない|ん)"),
        ("〜ちゃう / 〜じゃう (〜てしまう)", "[ちじ]ゃ[うえっわお]"),
        ("〜てしまう", "[てで]しま[うっいわえ]"),
        ("〜なきゃ / 〜なくちゃ / 〜ねば (must)", "なきゃ|なくちゃ|なければ|なくては|ねば"),
        ("〜なさい", "なさい"),
        ("〜ておく / 〜とく", "[てで]お[くきかけい]|[とど][くきけ](?=[^ぁ-ん]|$)"),
        ("〜てくる / 〜ていく", "[てで](くる|き[たま]|い[くかっけ])"),
        ("〜てもいい / 〜てはいけない / 〜ちゃだめ", "[てで]も(いい|良い|構わ)|[てで]は(いけ|だめ|ならな)|[ちじ]ゃ(いけ|だめ|ダメ)"),
        ("〜ばいい / 〜たらいい", "ば(いい|良い)|たら(いい|良い)"),
        ("〜たら (if / when)", "[たっだ]ら(?!い)"),
        ("〜ば (conditional)", "[えけげせてねべめれ]ば(?![かり])"),
        ("〜なら", "なら(?!ない|ず)"),
        ("〜ても / 〜でも (even if)", "[てで]も"),
        ("〜のに", "のに"),
        ("〜ながら", "ながら"),
        ("〜ために / 〜ように", "ため(に|の)|ように"),
        ("volitional 〜よう / 〜ようとする", "[おこそとのもろよ]う(と|か|ぜ|ぞ)|よう(と|か|ぜ|ぞ)"),
        ("〜そう (looks like / I hear)", "そう(だ|な|に|です|じゃ)"),
        ("〜らしい / 〜みたい", "らしい|みたい"),
        ("〜はず / 〜わけ / 〜べき", "はず|わけ|べき"),
        ("〜んだ / 〜のだ (explaining)", "んだ|んです|のだ|のです"),
        ("〜だろう / 〜でしょう", "だろ|でしょ"),
        ("passive / potential 〜られる", "られ|[かさたなまらがばわ]れ(る|た|ない|て)"),
        ("causative 〜させる", "させ|[かさたなまらがばわ]せ(る|た|ない|て)"),
        ("negative 〜ず / 〜ずに / 〜ぬ", "ず(に|と|$)|[ぁ-ゖ]ぬ(?![ぁ-ゖ])"),
        ("rough 〜ねえ (〜ない)", "ねえ|ねぇ|ねー"),
        ("〜じゃん / 〜じゃないか", "じゃん|じゃねえか|じゃないか"),
        ("〜って (quoting / topic)", "って"),
        ("〜しか〜ない", "しか"),
        ("〜ばかり / 〜ばっか / 〜だけ", "ばかり|ばっか|だけ"),
        ("〜くせに", "くせに"),
        ("〜もの / 〜もん (reason, emphasis)", "もん(?!だい)|ものか|もんか"),
        ("sentence-final ぞ / ぜ", "[ぞぜゾ](?=[！!？?。…―\\s]|$)"),
        ("sentence-final わ / かしら", "わ(?=[よね！!？?。…―\\s]|$)|かしら"),
        ("sentence-final よ / ね / な", "[よねな](?=[！!？?。…―\\s]|$)"),
        ("polite / humble (keigo)", "ございま|いらっしゃ|おっしゃ|申し|参り|致し|いたし|くださ"),
        ("dialect / character speech (オラ, だべ, やねん…)", "オラ|おら|だべ|べさ|じゃけ|やねん|せや"),
        ("〜やがる (rough)", "やが[るっれ]"),
        ("〜てやる / 〜てあげる / 〜てくれる / 〜てもらう", "[てで](や[るっろ]|あげ|くれ|もら)"),
    ]

    struct Candidate { var label: String; var count: Int; var cues: [Int] }

    static func scan(ja: [Cue]) -> [Candidate] {
        let lines = ja.map { EpisodeVocab.clean($0.text) }
        var out: [Candidate] = []
        for (label, re) in patterns {
            guard let rx = try? NSRegularExpression(pattern: re) else { continue }
            var c = Candidate(label: label, count: 0, cues: [])
            for (i, l) in lines.enumerated() {
                let n = rx.numberOfMatches(in: l, range: NSRange(l.startIndex..., in: l))
                if n > 0 { c.count += n; c.cues.append(i) }
            }
            if c.count > 0 { out.append(c) }
        }
        return out.sorted { $0.count > $1.count }
    }

    /// How many grammar points the AI picks (Settings or the panel's menu; 5–20, default 10).
    static var pointCount: Int {
        get { let n = UserDefaults.standard.integer(forKey: "prepGrammar"); return n == 0 ? 10 : min(20, max(5, n)) }
        set { UserDefaults.standard.set(min(20, max(5, newValue)), forKey: "prepGrammar") }
    }
    static let pointCountChoices = [5, 8, 10, 12, 15, 20]

    static func instructions(count n: Int) -> String {
        instructionsTemplate.replacingOccurrences(of: "{N}", with: "\(n)")
            .replacingOccurrences(of: "{LEVEL}", with: LearnerLevel.current.promptDescription)
    }

    private static let instructionsTemplate = """
    You are an experienced Japanese teacher. A learner ({LEVEL}) is about to watch the \
    episode below with Japanese subtitles. Besides vocabulary, the grammar of real dialogue often loses them. \
    Prepare a short grammar briefing: the {N} grammar points that will most help them follow THIS episode.

    You get the full Japanese script (cue number, time, text) and a pre-scan that counts common conversational \
    patterns with the cues they appear in (the counts are rough hints; read the actual lines).

    Rank by: how often the point occurs × how much it matters for following the dialogue × how likely a learner at \
    this level is to miss it. Prefer casual contractions (〜てる, 〜ちゃう, 〜なきゃ…), rough / childish / feminine / \
    dialect speech markers, conditionals, passive and causative, set patterns and sentence-final particles whose \
    nuance matters. Skip what they surely know (です/ます, plain past, は/が/を, 〜たい). You may pick a point the \
    pre-scan missed if it clearly matters.

    For each point:
    - pattern: a short label as learners would look it up, e.g. 〜ちゃう / 〜ちゃった
    - meaning: plain-English meaning and the nuance it adds, in one or two short sentences
    - register: one word: casual, rough, childish, feminine, polite, formal, dialect or neutral
    - formation: one line on how it is formed, e.g. "て-form + しまう → 〜ちゃう (で → 〜じゃう)"
    - examples: 2 or 3 lines from the script that clearly contain it, as {cue, hit}: the cue number and the exact \
    substring of that line that shows the pattern. Prefer short lines that give away as little of the plot as possible.
    """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "points": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "pattern": ["type": "string"],
                        "meaning": ["type": "string"],
                        "register": ["type": "string"],
                        "formation": ["type": "string"],
                        "examples": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": ["cue": ["type": "integer"], "hit": ["type": "string"]],
                                "required": ["cue", "hit"],
                                "additionalProperties": false,
                            ],
                        ],
                    ],
                    "required": ["pattern", "meaning", "register", "formation", "examples"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["points"],
        "additionalProperties": false,
    ]

    static func knownGrammar() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: "knownGrammar") ?? []) }
    static func setKnownGrammar(_ s: Set<String>) { UserDefaults.standard.set(s.sorted(), forKey: "knownGrammar") }

    static func run(video: URL, ja: [Cue], en: [Cue]?, known: Set<String>, model: String = AI.prepModel, count: Int = EpisodeGrammar.pointCount) async throws -> (points: [GrammarPoint], seconds: Double, usage: String, model: String, requested: Int) {
        let t0 = Date()
        guard !ja.isEmpty else { throw EpisodeVocab.Failure(message: "This episode has no Japanese subtitles.") }
        let title = video.deletingPathExtension().lastPathComponent
        let cands = scan(ja: ja)
        let script = "Episode: \(title)\nFull Japanese script (cue number, time, text):\n" +
            ja.enumerated().map { EpisodeTranslation.cueLine($0.offset + 1, $0.element) }.joined(separator: "\n")
        var user = "Pre-scan of common patterns (label | matches | cues):\n" +
            cands.map { "\($0.label) | ×\($0.count) | " + $0.cues.prefix(10).map { "#\($0 + 1)" }.joined(separator: " ") }.joined(separator: "\n")
        if !known.isEmpty { user += "\n\nThe learner marked these grammar points as known; don't pick them: " + known.sorted().joined(separator: "、") }

        let json: Any, usage: ClaudeClient.Usage
        do {
            (json, usage) = try await AI.json(instructions: instructions(count: count), context: script, user: user, schema: schema,
                                              effort: "low", model: model, timeout: EpisodeVocab.timeout)
        } catch {
            if Date().timeIntervalSince(t0) >= EpisodeVocab.timeout - 2 { throw EpisodeVocab.Failure(message: "Claude took longer than \(Int(EpisodeVocab.timeout)) s. Try again.") }
            throw error
        }
        guard let items = (json as? [String: Any])?["points"] as? [[String: Any]] else { throw EpisodeVocab.Failure(message: "Claude's answer had no grammar list.") }
        let lines = ja.map { EpisodeVocab.clean($0.text) }
        var points: [GrammarPoint] = []
        for item in items {
            let s = { (k: String) in (item[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            guard !s("pattern").isEmpty, !points.contains(where: { $0.pattern == s("pattern") }) else { continue }
            var examples: [VocabExample] = []
            var seen = Set<Int>()
            for ex in (item["examples"] as? [[String: Any]]) ?? [] {
                guard let n = (ex["cue"] as? Int) ?? (ex["cue"] as? NSNumber)?.intValue, lines.indices.contains(n - 1), seen.insert(n).inserted else { continue }
                let line = lines[n - 1]
                let hit = (ex["hit"] as? String).flatMap { $0.isEmpty || !line.contains($0) ? nil : $0 }
                examples.append(VocabExample(ja: line, en: EpisodeVocab.english(for: ja[n - 1], in: en), start: ja[n - 1].start, hit: hit))
                if examples.count == 3 { break }
            }
            guard !examples.isEmpty else { continue }   // only points backed by real lines
            examples.sort { $0.start < $1.start }
            points.append(GrammarPoint(pattern: s("pattern"), meaning: s("meaning"), register: s("register").lowercased(),
                                       formation: s("formation"), count: 0, examples: examples))
            if points.count == count { break }
        }
        guard !points.isEmpty else { throw EpisodeVocab.Failure(message: "Claude didn't return usable grammar points. Try again.") }
        return (points, Date().timeIntervalSince(t0), usage.summary, model, count)
    }
}
