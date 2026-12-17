import Foundation
import NaturalLanguage

// MARK: - Languages
//
// DualSub has two roles: the *learning* language (top line: looked up, explained, prepped) and the *support*
// language (bottom line, and the language translations and explanations are written in). Neither is hard-coded.
// Everything specific to one language lives in its LanguagePack; feature code asks `Languages.pack`.
// See docs/multi-language.md.

/// Identity of a language: names, the tags subtitle files and tracks use for it, and its system voice locale.
struct LanguageInfo: Hashable, Identifiable {
    var id: String { code }
    let code: String          // ISO 639-1, e.g. "ja"
    let name: String          // English name, e.g. "Japanese"
    let native: String        // e.g. "日本語"
    let tags: Set<String>     // lower-case tags that mean this language in file names and track metadata
    let voiceLocale: String   // BCP-47 locale for Apple's voices
    var rtl = false
}

enum Languages {
    static let all: [LanguageInfo] = [
        LanguageInfo(code: "ja", name: "Japanese", native: "日本語", tags: ["ja", "jp", "jpn", "japanese", "jap"], voiceLocale: "ja-JP"),
        LanguageInfo(code: "en", name: "English", native: "English", tags: ["en", "eng", "english"], voiceLocale: "en-US"),
        LanguageInfo(code: "es", name: "Spanish", native: "Español", tags: ["es", "spa", "spanish", "esp", "español", "espanol", "lat", "latino"], voiceLocale: "es-ES"),
        LanguageInfo(code: "zh", name: "Chinese", native: "中文", tags: ["zh", "chi", "zho", "chinese", "cmn", "mandarin", "chs", "cht", "sc", "tc"], voiceLocale: "zh-CN"),
        LanguageInfo(code: "ko", name: "Korean", native: "한국어", tags: ["ko", "kor", "korean"], voiceLocale: "ko-KR"),
        LanguageInfo(code: "fr", name: "French", native: "Français", tags: ["fr", "fre", "fra", "french"], voiceLocale: "fr-FR"),
        LanguageInfo(code: "de", name: "German", native: "Deutsch", tags: ["de", "ger", "deu", "german"], voiceLocale: "de-DE"),
        LanguageInfo(code: "it", name: "Italian", native: "Italiano", tags: ["it", "ita", "italian"], voiceLocale: "it-IT"),
        LanguageInfo(code: "pt", name: "Portuguese", native: "Português", tags: ["pt", "por", "portuguese"], voiceLocale: "pt-BR"),
        LanguageInfo(code: "ru", name: "Russian", native: "Русский", tags: ["ru", "rus", "russian"], voiceLocale: "ru-RU"),
        LanguageInfo(code: "ar", name: "Arabic", native: "العربية", tags: ["ar", "ara", "arabic"], voiceLocale: "ar-SA", rtl: true),
        LanguageInfo(code: "vi", name: "Vietnamese", native: "Tiếng Việt", tags: ["vi", "vie", "vietnamese"], voiceLocale: "vi-VN"),
        LanguageInfo(code: "th", name: "Thai", native: "ไทย", tags: ["th", "tha", "thai"], voiceLocale: "th-TH"),
        LanguageInfo(code: "id", name: "Indonesian", native: "Bahasa Indonesia", tags: ["id", "ind", "indonesian"], voiceLocale: "id-ID"),
        LanguageInfo(code: "hi", name: "Hindi", native: "हिन्दी", tags: ["hi", "hin", "hindi"], voiceLocale: "hi-IN"),
        LanguageInfo(code: "tr", name: "Turkish", native: "Türkçe", tags: ["tr", "tur", "turkish"], voiceLocale: "tr-TR"),
        LanguageInfo(code: "nl", name: "Dutch", native: "Nederlands", tags: ["nl", "dut", "nld", "dutch"], voiceLocale: "nl-NL"),
        LanguageInfo(code: "pl", name: "Polish", native: "Polski", tags: ["pl", "pol", "polish"], voiceLocale: "pl-PL"),
        LanguageInfo(code: "sv", name: "Swedish", native: "Svenska", tags: ["sv", "swe", "swedish"], voiceLocale: "sv-SE"),
    ]

    static func info(_ code: String) -> LanguageInfo {
        all.first { $0.code == code } ?? LanguageInfo(code: code, name: code.uppercased(), native: code, tags: [code], voiceLocale: code)
    }

    /// Language code for a file-name tag or track language ("jpn", "ja-JP", "English" → "ja", "ja", "en").
    static func code(forTag raw: String) -> String? {
        let t = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if let l = all.first(where: { $0.tags.contains(t) }) { return l.code }
        let head = String(t.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(t))
        if let l = all.first(where: { $0.tags.contains(head) }) { return l.code }
        return all.first(where: { t.hasPrefix($0.code) })?.code
    }

    /// Exact tag match only (for the dot-separated parts of a subtitle file name).
    static func code(forExactTag raw: String) -> String? {
        let t = raw.lowercased()
        return all.first(where: { $0.tags.contains(t) })?.code
    }

    // MARK: The current pair (Settings ▸ Languages)

    static var learning: String {
        get { UserDefaults.standard.string(forKey: "learningLanguage") ?? "ja" }
        set { UserDefaults.standard.set(newValue, forKey: "learningLanguage") }
    }
    static var support: String {
        get { UserDefaults.standard.string(forKey: "supportLanguage") ?? "en" }
        set { UserDefaults.standard.set(newValue, forKey: "supportLanguage") }
    }
    static var learningInfo: LanguageInfo { info(learning) }
    static var supportInfo: LanguageInfo { info(support) }

    /// The pack for the language being learned.
    static var pack: LanguagePack { pack(for: learning) }

    private static let packLock = NSLock()
    nonisolated(unsafe) private static var packs: [String: LanguagePack] = [:]
    static func pack(for code: String) -> LanguagePack {
        packLock.lock(); defer { packLock.unlock() }
        if let p = packs[code] { return p }
        let p: LanguagePack = code == "ja" ? JapanesePack() : GenericPack(info: info(code))
        packs[code] = p
        return p
    }

    // MARK: Per-language storage

    /// UserDefaults key for something saved per learning language, e.g. "knownWords.ja".
    static func key(_ base: String, _ code: String? = nil) -> String { "\(base).\(code ?? learning)" }

    /// One-time move of data saved before languages were configurable (all of it was Japanese).
    static func migrate() {
        let d = UserDefaults.standard
        for base in ["knownWords", "knownGrammar", "learnerLevel"] where d.object(forKey: key(base, "ja")) == nil {
            if let v = d.object(forKey: base) { d.set(v, forKey: key(base, "ja")) }
        }
        LookupLog.migrate()
    }

    // MARK: Learner level

    /// "My level" for the learning language, on the pack's scale (or a generic one).
    static var learnerLevel: LearnerLevel {
        get {
            let options = pack.learnerLevels
            let id = UserDefaults.standard.string(forKey: key("learnerLevel"))
            return options.first { $0.id == id } ?? options.first { $0.id == pack.defaultLearnerLevel } ?? options[0]
        }
        set { UserDefaults.standard.set(newValue.id, forKey: key("learnerLevel")) }
    }
}

// MARK: - Levels

/// One choice for "My level". `easyFrom`: words whose pack level rank is ≥ this count as easy (rank: higher = easier).
struct LearnerLevel: Hashable, Identifiable {
    let id: String
    let label: String
    let short: String
    let promptDescription: String     // fills "A learner (…)" in AI prompts
    var easyFrom: Int? = nil
    var includesBasics = false        // a beginner: keep the most basic words in lists

    func isEasy(_ rank: Int?) -> Bool {
        guard let rank, let easyFrom else { return false }
        return rank >= easyFrom
    }
}

// MARK: - Tokens and dictionary

struct WordToken: Hashable, Identifiable {
    var id: Int { offset }
    var text: String
    var offset: Int       // character offset in the line
    var isWord: Bool
}

protocol LanguageDictionary: AnyObject {
    var isAvailable: Bool { get }
    /// Longest dictionary match at the start of `text` (with conjugations), and its entries.
    func scan(_ text: String, maxLength: Int, includeShorter: Bool) -> (Int, [LookupResult])
    func lookupExact(_ s: String) -> [LookupResult]
}

extension LanguageDictionary {
    func scan(_ text: String) -> (Int, [LookupResult]) { scan(text, maxLength: 16, includeShorter: true) }
}

// MARK: - Language packs

/// Everything specific to one language. Only `info`, `tokenize` and `looksLike` are essential; features hide
/// cleanly when a part is missing (no dictionary: no lookup card; no levels: no level tags; and so on).
protocol LanguagePack: AnyObject {
    var info: LanguageInfo { get }

    // Text
    /// Characters of this language's script (used to tell real lines from music notes and sound effects).
    func isLearningChar(_ c: Character) -> Bool
    /// Whether a sample of subtitle text is in this language.
    func looksLike(_ sample: String) -> Bool
    /// Language-specific clean-up of raw subtitle text (e.g. inline readings in brackets).
    func cleanSubtitle(_ s: String) -> String
    /// Words and the text between them, with character offsets.
    func tokenize(_ line: String) -> [WordToken]

    // Dictionary and readings
    var dictionary: LanguageDictionary? { get }
    /// Reading of a phrase shown above the line (furigana, pinyin…), or nil if the language has none.
    func reading(of text: String) -> String?
    /// Name of the readings in Settings ("Furigana"), or nil when the pack has none.
    var readingName: String? { get }

    // Levels
    /// Name of the level scale ("JLPT"), or nil.
    var levelScaleName: String? { get }
    /// Level rank of a word (higher = easier), or nil if it isn't on the pack's lists.
    func level(_ word: String, reading: String?) -> Int?
    func levelLabel(_ rank: Int) -> String
    var learnerLevels: [LearnerLevel] { get }
    var defaultLearnerLevel: String { get }

    // Episode Prep and coverage (local, no AI)
    func vocabCandidates(_ cues: [Cue], known: Set<String>, limit: Int, includeBasic: Bool, hideEasy: Bool) -> [EpisodeVocab.Candidate]
    /// Every grammar pattern in the episode, with examples.
    func grammarPatterns(_ cues: [Cue], support: [Cue]?) -> [PatternHit]
    /// Rough counts of conversational patterns that guide the AI's grammar briefing.
    func grammarPreScan(_ cues: [Cue]) -> [EpisodeGrammar.Candidate]

    // Voice
    /// Whether the pack's own natural voice engine (VOICEVOX for Japanese) can be used.
    var hasNaturalVoice: Bool { get }
    /// Apple voice names to prefer among voices of equal quality.
    var preferredVoices: [String] { get }

    // AI
    /// Extra notes for AI prompts (how to gloss, which registers matter…).
    var promptNotes: String { get }
}

extension LanguagePack {
    func levelLabel(_ rank: Int?) -> String? { rank.map { levelLabel($0) } }
    func levelLabel(_ word: String, reading: String?) -> String? { levelLabel(level(word, reading: reading)) }
    /// Whether a line has any text in this language.
    func hasText(_ s: String) -> Bool { s.contains(where: isLearningChar) }
}

/// Generic levels for languages without their own scale (used only to describe the learner to the AI).
let genericLearnerLevels: [LearnerLevel] = [
    LearnerLevel(id: "beginner", label: "Beginner", short: "Beginner",
                 promptDescription: "a beginner who knows only the most basic words and grammar", includesBasics: true),
    LearnerLevel(id: "elementary", label: "Elementary", short: "Elementary", promptDescription: "an elementary learner (around CEFR A2)"),
    LearnerLevel(id: "intermediate", label: "Intermediate", short: "Intermediate", promptDescription: "an intermediate learner (around CEFR B1–B2); skip basic items"),
    LearnerLevel(id: "advanced", label: "Advanced", short: "Advanced",
                 promptDescription: "an advanced learner (around CEFR C1); pick only rare, slang, idiomatic or specialised items"),
]

/// A language with no pack of its own: dual subtitles, Explain, Episode Prep (AI picks from word counts) and the
/// system voice still work; there is no dictionary, readings or level tags.
final class GenericPack: LanguagePack {
    let info: LanguageInfo
    init(info: LanguageInfo) { self.info = info }

    private var nlLanguage: NLLanguage { NLLanguage(rawValue: info.code) }

    func isLearningChar(_ c: Character) -> Bool { c.isLetter }
    func looksLike(_ sample: String) -> Bool {
        let r = NLLanguageRecognizer()
        r.processString(String(sample.prefix(4000)))
        return r.dominantLanguage.map { $0.rawValue.hasPrefix(info.code) } ?? false
    }
    func cleanSubtitle(_ s: String) -> String { s }
    func tokenize(_ line: String) -> [WordToken] { Tokenizer.words(line, language: nlLanguage) }

    var dictionary: LanguageDictionary? { nil }
    func reading(of text: String) -> String? { nil }
    var readingName: String? { nil }

    var levelScaleName: String? { nil }
    func level(_ word: String, reading: String?) -> Int? { nil }
    func levelLabel(_ rank: Int) -> String { "" }
    var learnerLevels: [LearnerLevel] { genericLearnerLevels }
    var defaultLearnerLevel: String { "elementary" }

    /// Most frequent words (3+ letters), lower-cased; the AI decides which matter.
    func vocabCandidates(_ cues: [Cue], known: Set<String>, limit: Int, includeBasic: Bool, hideEasy: Bool) -> [EpisodeVocab.Candidate] {
        var byWord: [String: EpisodeVocab.Candidate] = [:]
        for (ci, cue) in cues.enumerated() {
            for tok in tokenize(EpisodeVocab.clean(cue.text)) where tok.isWord && tok.text.count >= 3 {
                let w = tok.text.lowercased()
                if known.contains(w) { continue }
                var c = byWord[w] ?? EpisodeVocab.Candidate(id: abs(w.hashValue), headword: w, reading: nil, glosses: [], pos: [],
                                                            common: false, forms: [w, tok.text])
                c.count += 1
                if c.cues.last != ci { c.cues.append(ci) }
                byWord[w] = c
            }
        }
        return byWord.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.headword < $1.headword }.prefix(limit).map { $0 }
    }
    func grammarPatterns(_ cues: [Cue], support: [Cue]?) -> [PatternHit] { [] }
    func grammarPreScan(_ cues: [Cue]) -> [EpisodeGrammar.Candidate] { [] }

    var hasNaturalVoice: Bool { false }
    var preferredVoices: [String] { [] }
    var promptNotes: String { "" }
}

enum Tokenizer {
    /// Word tokens from NLTokenizer, with the characters between words as single non-word tokens.
    static func words(_ line: String, language: NLLanguage?) -> [WordToken] {
        let tok = NLTokenizer(unit: .word)
        if let language { tok.setLanguage(language) }
        tok.string = line
        var tokens: [WordToken] = []
        var cursor = line.startIndex
        func add(_ s: Substring, isWord: Bool) {
            guard !s.isEmpty else { return }
            let offset = line.distance(from: line.startIndex, to: s.startIndex)
            tokens.append(WordToken(text: String(s), offset: offset, isWord: isWord))
        }
        tok.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
            if cursor < range.lowerBound {
                // punctuation / spaces between words: one token per character
                for i in line[cursor..<range.lowerBound].indices { add(line[i...i], isWord: false) }
            }
            add(line[range], isWord: true)
            cursor = range.upperBound
            return true
        }
        if cursor < line.endIndex { for i in line[cursor...].indices { add(line[i...i], isWord: false) } }
        return tokens
    }
}
