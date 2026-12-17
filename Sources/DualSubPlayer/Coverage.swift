import Foundation

// MARK: - Learner level

/// "My level" (Settings): tells the AI what counts as easy, and whether All words hides very basic words.
/// There is no JLPT word list in the app, so below the AI lists the level only decides whether the basic
/// stoplist (N5-level words) is hidden.
enum LearnerLevel: String, CaseIterable, Identifiable {
    case beginner, n5, n4, n3, n2
    var id: String { rawValue }

    static var current: LearnerLevel {
        get { LearnerLevel(rawValue: UserDefaults.standard.string(forKey: "learnerLevel") ?? "") ?? .n5 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "learnerLevel") }
    }

    var label: String {
        switch self {
        case .beginner: return "Beginner"
        case .n5: return "N5 (knows the basics)"
        case .n4: return "N4"
        case .n3: return "N3"
        case .n2: return "N2 or above"
        }
    }

    var short: String { self == .beginner ? "Beginner" : self == .n2 ? "N2+" : rawValue.uppercased() }

    /// Fills "A learner (…)" in the Episode Prep prompts.
    var promptDescription: String {
        switch self {
        case .beginner: return "a beginner who knows kana and only the most basic words and grammar"
        case .n5: return "comfortable with JLPT N5 basics"
        case .n4: return "comfortable with JLPT N4 vocabulary and grammar; skip anything at N5 or N4"
        case .n3: return "comfortable with JLPT N3; skip anything at N3 or easier"
        case .n2: return "upper-intermediate, comfortable with JLPT N2; pick only N1-level, rare, slang, dialect or specialised items"
        }
    }
}

// MARK: - Every word / every grammar pattern (local, no AI)

/// One word from the episode for the All words tab.
struct EpisodeWord: Identifiable, Equatable {
    var id: Int                      // JMdict entry id
    var word: String
    var reading: String?
    var gloss: String
    var forms: Set<String>
    var common: Bool
    var count: Int
    var first: VocabExample          // first line it appears in
    var jlpt: Int?                   // 5 = N5 … 1 = N1, nil if not on the JLPT lists
}

/// One grammar pattern or conjugation found in the episode.
struct PatternHit: Identifiable, Equatable {
    var id: String { label }
    var label: String
    var count: Int                   // lines it appears in
    var examples: [VocabExample]     // up to 3, in episode order
}

enum EpisodeCoverage {
    /// Every non-trivial word, in order of first appearance (known words included; the panel dims them).
    static func words(ja: [Cue], en: [Cue]?) -> [EpisodeWord] {
        let cands = EpisodeVocab.candidates(ja: ja, known: [], limit: .max, hideEasy: false)
        return cands.compactMap { c -> EpisodeWord? in
            guard let ci = c.cues.first else { return nil }
            let cue = ja[ci]
            return EpisodeWord(id: c.id, word: c.headword, reading: c.reading == c.headword ? nil : c.reading,
                               gloss: c.glosses.prefix(2).joined(separator: "; "), forms: c.forms, common: c.common, count: c.count,
                               first: VocabExample(ja: EpisodeVocab.clean(cue.text), en: EpisodeVocab.english(for: cue, in: en), start: cue.start),
                               jlpt: c.jlpt)
        }
        .sorted { $0.first.start != $1.first.start ? $0.first.start < $1.first.start : $0.id < $1.id }
    }

    /// Conjugations everyone learns first; hidden unless the level is Beginner.
    static let basicReasons: Set<String> = ["polite", "polite past", "polite negative", "polite past negative", "past", "te",
                                            "negative", "polite te", "adverb", "attributive", "polite imperative"]

    /// Learner-facing names for the deinflector's reasons. Patterns the regex pre-scan also finds share a label.
    static let reasonLabels: [String: String] = [
        "-te iru": "〜ている / 〜てる (ongoing, state)", "-te oru": "〜ておる / 〜とる",
        "-te shimau": "〜てしまう / 〜ちゃう (completely, regret)", "-chau": "〜てしまう / 〜ちゃう (completely, regret)",
        "-chimau": "〜てしまう / 〜ちゃう (completely, regret)",
        "-te oku": "〜ておく / 〜とく (in advance)", "-te aru": "〜てある (has been done)",
        "-te iku": "〜ていく / 〜てくる (direction, change)", "-te kuru": "〜ていく / 〜てくる (direction, change)",
        "-te kureru": "〜てくれる / 〜てあげる / 〜てもらう (favours)", "-te ageru": "〜てくれる / 〜てあげる / 〜てもらう (favours)",
        "-te morau": "〜てくれる / 〜てあげる / 〜てもらう (favours)",
        "-te miru": "〜てみる (try doing)", "-te hoshii": "〜てほしい (want someone to)",
        "please": "〜てください / 〜てくれ (requests)", "-te wa": "〜ては / 〜ちゃ", "-te mo": "〜ても (even if)",
        "conditional": "〜たら / 〜ば (if, when)", "-tari": "〜たり〜たり (things like)", "past volitional": "〜たろう",
        "want": "〜たい / 〜たがる (want to)", "imperative": "imperative (commands: 〜ろ, 〜なさい, 〜な)",
        "while": "〜ながら (while)", "seemingly": "〜そう (looks like)", "too much": "〜すぎる (too much)",
        "easy to": "〜やすい (easy to)", "hard to": "〜にくい / 〜づらい (hard to)", "way of": "〜方 (way of doing)",
        "passive": "passive / potential 〜られる", "potential": "potential (can do: 〜える, 〜られる)",
        "causative": "causative 〜させる", "causative passive": "causative passive 〜させられる",
        "volitional": "volitional 〜よう / 〜おう (let's)", "polite volitional": "volitional 〜よう / 〜おう (let's)",
        "must": "〜なきゃ / 〜なくちゃ (must)", "without": "〜ずに (without)",
        "polite": "polite 〜ます", "polite past": "polite 〜ます", "polite negative": "polite 〜ます",
        "polite past negative": "polite 〜ます", "polite te": "polite 〜ます", "past": "plain past 〜た",
        "te": "て-form", "negative": "negative 〜ない",
        "passive/potential": "passive / potential 〜られる", "become": "〜くなる / 〜になる (become)",
        "make": "〜くする (make it)", "noun": "〜さ (adjective → noun)", "-ge": "〜げ (seeming)",
        "-ku mo": "〜くも", "too": "〜すぎる (too much)", "polite imperative": "polite 〜ます",
    ]

    /// Regex pre-scan labels that mean the same as a deinflector label.
    static let regexSame: [String: String] = [
        "〜てる / 〜てた (casual 〜ている / 〜ていた)": "〜ている / 〜てる (ongoing, state)",
        "〜ちゃう / 〜じゃう (〜てしまう)": "〜てしまう / 〜ちゃう (completely, regret)",
        "〜てしまう": "〜てしまう / 〜ちゃう (completely, regret)",
        "〜なきゃ / 〜なくちゃ / 〜ねば (must)": "〜なきゃ / 〜なくちゃ (must)",
        "〜ておく / 〜とく": "〜ておく / 〜とく (in advance)",
        "〜てくる / 〜ていく": "〜ていく / 〜てくる (direction, change)",
        "〜てやる / 〜てあげる / 〜てくれる / 〜てもらう": "〜てくれる / 〜てあげる / 〜てもらう (favours)",
        "〜ながら": "〜ながら (while)",
        "〜たら (if / when)": "〜たら / 〜ば (if, when)", "〜ば (conditional)": "〜たら / 〜ば (if, when)",
        "〜ても / 〜でも (even if)": "〜ても (even if)",
        "volitional 〜よう / 〜ようとする": "volitional 〜よう / 〜おう (let's)",
        "causative 〜させる": "causative 〜させる",
        "passive / potential 〜られる": "passive / potential 〜られる",
    ]

    /// Every grammar pattern in the episode: the deinflector's conjugations for each word plus the regex pre-scan.
    static func patterns(ja: [Cue], en: [Cue]?) -> [PatternHit] {
        let showBasic = LearnerLevel.current == .beginner
        var hits: [String: [(cue: Int, hit: String)]] = [:]
        func add(_ label: String, _ cue: Int, _ hit: String) {
            if hits[label]?.last?.cue == cue { return }
            hits[label, default: []].append((cue, hit))
        }
        let dict = JMDict.shared
        let lines = ja.map { EpisodeVocab.clean($0.text) }
        for (ci, line) in lines.enumerated() {
            if dict.isAvailable {
                let chars = Array(line)
                var covered = 0
                for tok in JMDict.tokenize(line) where tok.isWord {
                    guard tok.offset >= covered else { continue }
                    let (len, results) = dict.scan(String(chars[tok.offset...]), includeShorter: false)
                    guard len > 0, let r = results.first else { continue }
                    covered = tok.offset + len
                    // Conjugations end in hiragana; katakana names "deinflect" by accident (エレン → potential of エル).
                    guard r.matched.unicodeScalars.contains(where: { (0x3041...0x3096).contains($0.value) }) else { continue }
                    // Short interjections read as verb forms (ほい → imperative of ほう) are noise.
                    let isVerbOrAdj = r.entry.pos.contains { $0.hasPrefix("v") || $0.hasPrefix("adj") }
                    guard isVerbOrAdj, r.matched.count >= 3 || r.reasons.count > 1 || r.matched.contains(where: EpisodeVocab.isKanji) else { continue }
                    for reason in r.reasons where showBasic || !basicReasons.contains(reason) {
                        add(reasonLabels[reason] ?? reason, ci, r.matched)
                    }
                }
            }
            // The regex pre-scan only for patterns the deinflector can't see (it is precise; the regexes are rough hints).
            for (label, re) in EpisodeGrammar.patterns where regexSame[label] == nil {
                guard let rx = try? NSRegularExpression(pattern: re),
                      let m = rx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let r = Range(m.range, in: line) else { continue }
                add(regexSame[label] ?? label, ci, String(line[r]))
            }
        }
        return hits.map { label, list in
            let sorted = list.sorted { $0.cue < $1.cue }
            var unique: [(cue: Int, hit: String)] = []
            for h in sorted where unique.last?.cue != h.cue { unique.append(h) }
            let ex = unique.prefix(3).map { h in
                VocabExample(ja: lines[h.cue], en: EpisodeVocab.english(for: ja[h.cue], in: en), start: ja[h.cue].start, hit: h.hit)
            }
            return PatternHit(label: label, count: unique.count, examples: ex)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
    }
}

// MARK: - Words looked up while watching (per episode)

struct LookedUpWord: Codable, Equatable, Identifiable {
    var id: String { word }
    var word: String
    var reading: String?
    var gloss: String
    var line: String
    var start: Double                // cue start (subtitle-file time) of the line it was looked up in
    var times: Int
}

enum LookupLog {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DualSubPlayer")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lookups.json")
    }
    private static func loadAll() -> [String: [LookedUpWord]] {
        guard let d = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [LookedUpWord]].self, from: d)) ?? [:]
    }
    static func words(for video: URL) -> [LookedUpWord] { loadAll()[video.path] ?? [] }
    static func set(_ words: [LookedUpWord], for video: URL) {
        if ProcessInfo.processInfo.environment["DUALSUB_SELFTEST"] != nil { return }   // tests don't touch the real log
        var all = loadAll()
        all[video.path] = words.isEmpty ? nil : words
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: url, options: .atomic) }
    }
}

extension PlayerModel {
    /// Called after a click or drag lookup on a subtitle: remembers the word for this episode's Review list.
    func recordLookup() {
        guard let video = current?.url, let r = results.first else { return }
        let word = r.headword
        var list = lookedUp
        if let i = list.firstIndex(where: { $0.word == word }) { list[i].times += 1 }
        else {
            let line = selection?.line ?? jaLine ?? ""
            let cue = tracks[.ja]?.cues.first { EpisodeVocab.clean($0.text) == EpisodeVocab.clean(line) }
            list.append(LookedUpWord(word: word, reading: r.reading, gloss: (r.entry.senses.first?.g ?? []).prefix(2).joined(separator: "; "),
                                     line: EpisodeVocab.clean(line), start: cue?.start ?? time, times: 1))
        }
        lookedUp = list
        LookupLog.set(list, for: video)
    }

    func forgetLookup(_ word: String) {
        guard let video = current?.url else { return }
        lookedUp.removeAll { $0.word == word }
        LookupLog.set(lookedUp, for: video)
    }

    func isLookedUp(_ forms: Set<String>) -> Bool { lookedUp.contains { forms.contains($0.word) } }
}

/// Appends a line to ~/Library/Application Support/DualSubPlayer/diagnostics.log (errors worth investigating).
enum Diagnostics {
    static func note(_ s: String) {
        NSLog("DualSub %@", s)
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DualSubPlayer")
        let url = dir.appendingPathComponent("diagnostics.log")
        let line = ISO8601DateFormatter().string(from: Date()) + " " + s + "\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}

// MARK: - JLPT levels (Resources/jlpt.tsv)

/// JLPT vocabulary levels from Jonathan Waller's lists (CC BY) via Open Anki JLPT (MIT). 5 = N5 … 1 = N1.
enum JLPT {
    private static let table: (byWordReading: [String: Int], byWord: [String: Int]) = {
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: "jlpt", withExtension: "tsv") { candidates.append(u) }
        var dir = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<5 { candidates.append(dir.appendingPathComponent("Resources/jlpt.tsv")); dir = dir.deletingLastPathComponent() }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return ([:], [:]) }
        var wr: [String: Int] = [:], w: [String: Int] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 3, let n = Int(f[2]) else { continue }
            wr[f[0] + "|" + f[1]] = max(wr[f[0] + "|" + f[1]] ?? 0, n)
            w[f[0]] = max(w[f[0]] ?? 0, n)
        }
        return (wr, w)
    }()

    static var isAvailable: Bool { !table.byWord.isEmpty }

    /// Level (5 = N5 … 1 = N1) for a word, or nil if it isn't on the lists.
    static func level(_ word: String, reading: String?) -> Int? {
        if let r = reading, let n = table.byWordReading[word + "|" + r] { return n }
        if let n = table.byWord[word] { return n }
        // Kana-only spelling: match the kana entry (only when the word is written in kana).
        if reading == nil || reading == word, let n = table.byWordReading[word + "|" + word] { return n }
        return nil
    }

    static func label(_ n: Int?) -> String? { n.map { "N\($0)" } }
}

extension LearnerLevel {
    /// Lowest-numbered JLPT level that counts as easy: words at that level or easier (higher number) are hidden.
    private var easyFrom: Int? {
        switch self { case .beginner: return nil; case .n5: return 5; case .n4: return 4; case .n3: return 3; case .n2: return 2 }
    }
    /// True when a word at JLPT `level` is at or below this learner's level.
    func isEasy(_ level: Int?) -> Bool {
        guard let level, let from = easyFrom else { return false }
        return level >= from
    }
}
