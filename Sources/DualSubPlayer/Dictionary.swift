import Foundation
import NaturalLanguage
import SQLite3

struct Sense: Decodable, Hashable {
    var p: [String]
    var g: [String]
    var m: [String]?
    var i: [String]?
    var k: [String]?
    var r: [String]?
}

struct DictEntry: Identifiable, Hashable {
    var id: Int
    var kanji: [String]
    var kana: [String]
    var pos: [String]
    var senses: [Sense]
    var common: Bool
}

struct LookupResult: Identifiable, Hashable {
    var id: Int { entry.id }
    var matched: String          // surface text that matched
    var term: String             // dictionary form that was found
    var reasons: [String]        // e.g. ["negative", "past"]
    var entry: DictEntry

    /// Headword to show: the matching kanji form if any, else the first form.
    var headword: String {
        if entry.kanji.contains(term) { return term }
        if entry.kana.contains(term), entry.kanji.isEmpty { return term }
        return entry.kanji.first ?? entry.kana.first ?? term
    }
    var reading: String? {
        if entry.kanji.isEmpty { return nil }
        if entry.kana.contains(term) { return term }
        return entry.kana.first
    }
}

final class JMDict {
    static let shared = JMDict()
    private var db: OpaquePointer?
    private var stmt: OpaquePointer?
    private var cache: [String: [DictEntry]] = [:]
    private let lock = NSLock()
    private(set) var tagNames: [String: String] = [:]
    var isAvailable: Bool { db != nil }

    static func locate() -> URL? {
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: "jmdict", withExtension: "sqlite") { candidates.append(u) }
        if let env = ProcessInfo.processInfo.environment["DUALSUB_DICT"] { candidates.append(URL(fileURLWithPath: env)) }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<5 {
            candidates.append(dir.appendingPathComponent("Resources/jmdict.sqlite"))
            dir = dir.deletingLastPathComponent()
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    init() {
        guard let url = JMDict.locate() else { NSLog("DualSub: jmdict.sqlite not found"); return }
        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) != SQLITE_OK { db = nil; return }
        let sql = "SELECT e.id, e.kanji, e.kana, e.pos, e.senses, e.common FROM lookup l JOIN entry e ON e.id = l.entry WHERE l.key = ?"
        sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        var s: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='tags'", -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW,
           let c = sqlite3_column_text(s, 0) {
            let json = String(cString: c)
            tagNames = (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))) ?? [:]
        }
        sqlite3_finalize(s)
    }

    func entries(for key: String) -> [DictEntry] {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[key] { return c }
        guard let stmt else { return [] }
        sqlite3_reset(stmt)
        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        var out: [DictEntry] = []
        var seen = Set<Int>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = Int(sqlite3_column_int64(stmt, 0))
            guard seen.insert(id).inserted else { continue }
            func col(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
            let senses = (try? JSONDecoder().decode([Sense].self, from: Data(col(4).utf8))) ?? []
            out.append(DictEntry(id: id,
                                 kanji: col(1).split(separator: "\t").map(String.init),
                                 kana: col(2).split(separator: "\t").map(String.init),
                                 pos: col(3).split(separator: " ").map(String.init),
                                 senses: senses,
                                 common: sqlite3_column_int(stmt, 5) != 0))
        }
        if cache.count > 5000 { cache.removeAll() }
        cache[key] = out
        return out
    }

    static func ruleTypes(_ pos: [String]) -> Set<String> {
        var s = Set<String>()
        for p in pos {
            if p.hasPrefix("v1") { s.insert("v1") }
            else if p.hasPrefix("v5") { s.insert("v5") }
            else if p == "vk" { s.insert("vk") }
            else if p == "vs-i" || p == "vs-s" { s.insert("vs") }
            else if p == "vz" { s.insert("v1") }
            else if p.hasPrefix("adj-i") { s.insert("adj-i") }
        }
        return s
    }

    /// Looks up the longest dictionary word starting at the beginning of `text`.
    /// Returns the matched length (in characters) and results (best first).
    func scan(_ text: String, maxLength: Int = 16, includeShorter: Bool = true) -> (Int, [LookupResult]) {
        let chars = Array(text.prefix(maxLength))
        var results: [LookupResult] = []
        var seen = Set<Int>()
        var bestLength = 0
        for len in stride(from: chars.count, through: 1, by: -1) {
            let s = String(chars[0..<len])
            if s.first.map({ $0.isWhitespace || $0.isPunctuation }) ?? true { continue }
            let found = lookupExact(s)
            if found.isEmpty { continue }
            if bestLength == 0 { bestLength = len }
            for r in found where seen.insert(r.entry.id).inserted { results.append(r) }
            if !includeShorter || results.count >= 12 { break }
        }
        return (bestLength, results)
    }

    /// Looks up `s` as a (possibly inflected) word.
    func lookupExact(_ s: String) -> [LookupResult] {
        var variants = [s]
        let hira = s.applyingTransform(.hiraganaToKatakana, reverse: true) ?? s
        if hira != s { variants.append(hira) }
        var out: [LookupResult] = []
        var seen = Set<Int>()
        for v in variants {
            for d in Deinflector.shared.deinflect(v) {
                var entries = entries(for: d.term).filter { d.rules.isEmpty || !JMDict.ruleTypes($0.pos).isDisjoint(with: d.rules) }
                var term = d.term
                if entries.isEmpty, d.rules.contains("vs"), d.term.hasSuffix("する"), d.term.count > 2 {
                    term = String(d.term.dropLast(2))
                    entries = self.entries(for: term).filter { $0.pos.contains { $0.hasPrefix("vs") } }
                }
                for e in entries where seen.insert(e.id).inserted {
                    out.append(LookupResult(matched: s, term: term, reasons: d.reasons, entry: e))
                }
            }
        }
        // Prefer: fewer inflection steps, common words, exact-script match
        return out.sorted { a, b in
            let sa = score(a, s), sb = score(b, s)
            return sa != sb ? sa > sb : a.entry.id < b.entry.id
        }
    }

    private func score(_ r: LookupResult, _ surface: String) -> Int {
        var v = 0
        if r.entry.common { v += 50 }
        v -= r.reasons.count * 10
        if r.entry.kanji.contains(r.term) || (r.entry.kanji.isEmpty && r.entry.kana.contains(r.term)) { v += 20 }
        if r.entry.kana.first == r.term || r.entry.kanji.first == r.term { v += 5 }
        if r.entry.senses.first?.m?.contains("uk") == true && r.entry.kana.contains(r.term) { v += 15 }
        return v
    }

    // MARK: - Tokenizing and readings

    struct Token: Hashable, Identifiable {
        var id: Int { offset }
        var text: String
        var offset: Int       // character offset in the line
        var isWord: Bool
    }

    static func tokenize(_ line: String) -> [Token] {
        let tok = NLTokenizer(unit: .word)
        tok.setLanguage(.japanese)
        tok.string = line
        var tokens: [Token] = []
        var cursor = line.startIndex
        func add(_ s: Substring, isWord: Bool) {
            guard !s.isEmpty else { return }
            let offset = line.distance(from: line.startIndex, to: s.startIndex)
            tokens.append(Token(text: String(s), offset: offset, isWord: isWord))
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

    /// Hiragana reading of a short phrase (used for furigana on the whole line).
    static func reading(of text: String) -> String? {
        let cf = text as CFString
        let tokenizer = CFStringTokenizerCreate(nil, cf, CFRangeMake(0, CFStringGetLength(cf)), kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
        var out = ""
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                out += latin.applyingTransform(.latinToHiragana, reverse: false) ?? latin
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// Rule-based deinflection of Japanese verb and adjective conjugations
/// (modeled on the approach used by Yomichan/Rikai-style dictionaries).
final class Deinflector {
    static let shared = Deinflector()

    struct Rule { var from: String; var to: String; var rulesIn: Set<String>; var rulesOut: Set<String>; var reason: String }
    struct Result { var term: String; var rules: Set<String>; var reasons: [String] }

    private(set) var rules: [Rule] = []
    private var byLastChar: [Character: [Rule]] = [:]

    init() {
        build()
        for r in rules { if let c = r.from.last { byLastChar[c, default: []].append(r) } }
    }

    func deinflect(_ source: String) -> [Result] {
        var results = [Result(term: source, rules: [], reasons: [])]
        var seen: Set<String> = [source + "|"]
        var i = 0
        while i < results.count && results.count < 300 {
            let r = results[i]
            i += 1
            guard r.reasons.count < 6, let last = r.term.last, let candidates = byLastChar[last] else { continue }
            for rule in candidates {
                if !r.rules.isEmpty && r.rules.isDisjoint(with: rule.rulesIn) { continue }
                if r.rules.isEmpty && !r.reasons.isEmpty { continue }
                guard r.term.hasSuffix(rule.from), r.term.count - rule.from.count + rule.to.count > 0 else { continue }
                let term = String(r.term.dropLast(rule.from.count)) + rule.to
                guard !term.isEmpty else { continue }
                let key = term + "|" + rule.rulesOut.sorted().joined(separator: ",")
                if !seen.insert(key).inserted { continue }
                results.append(Result(term: term, rules: rule.rulesOut, reasons: [rule.reason] + r.reasons))
            }
        }
        return results
    }

    private func add(_ from: String, _ to: String, _ rin: [String], _ rout: [String], _ reason: String) {
        rules.append(Rule(from: from, to: to, rulesIn: Set(rin), rulesOut: Set(rout), reason: reason))
    }

    // Suffixes attached to the masu-stem (連用形)
    private let stemSuffixes: [(String, [String], String)] = [
        ("ます", [], "polite"), ("ました", [], "polite past"), ("ません", [], "polite negative"),
        ("ませんでした", [], "polite past negative"), ("ましょう", [], "polite volitional"), ("ましょ", [], "polite volitional"),
        ("まして", [], "polite te"), ("ませ", [], "polite imperative"), ("まする", [], "polite"),
        ("たい", ["adj-i"], "want"), ("たがる", ["v5"], "want"), ("なさい", [], "imperative"), ("な", [], "imperative"),
        ("ながら", [], "while"), ("そう", [], "seemingly"), ("すぎる", ["v1"], "too much"),
        ("やすい", ["adj-i"], "easy to"), ("にくい", ["adj-i"], "hard to"), ("づらい", ["adj-i"], "hard to"),
        ("たまえ", [], "imperative"), ("方", [], "way of"), ("かた", [], "way of"),
    ]

    // Auxiliaries after the te-form
    private let teAux: [(String, [String], String)] = [
        ("いる", ["v1"], "-te iru"), ("る", ["v1"], "-te iru"), ("おる", ["v5"], "-te oru"),
        ("しまう", ["v5"], "-te shimau"), ("おく", ["v5"], "-te oku"), ("ある", ["v5"], "-te aru"),
        ("いく", ["v5"], "-te iku"), ("く", ["v5"], "-te iku"), ("くる", ["vk"], "-te kuru"), ("くれる", ["v1"], "-te kureru"),
        ("あげる", ["v1"], "-te ageru"), ("もらう", ["v5"], "-te morau"), ("みる", ["v1"], "-te miru"),
        ("ほしい", ["adj-i"], "-te hoshii"), ("ください", [], "please"), ("くれ", [], "please"), ("は", [], "-te wa"),
        ("も", [], "-te mo"),
    ]

    private func teForms(_ te: String, dict: String, rout: [String]) {
        guard let last = te.last else { return }
        let stem = String(te.dropLast())
        let voiced = last == "で"
        add(te, dict, [], rout, "te")
        add(stem + (voiced ? "だ" : "た"), dict, [], rout, "past")
        add(stem + (voiced ? "だら" : "たら"), dict, [], rout, "conditional")
        add(stem + (voiced ? "だり" : "たり"), dict, [], rout, "-tari")
        add(stem + (voiced ? "だろう" : "たろう"), dict, [], rout, "past volitional")
        add(stem + (voiced ? "じゃう" : "ちゃう"), dict, ["v5"], rout, "-chau")
        add(stem + (voiced ? "じまう" : "ちまう"), dict, ["v5"], rout, "-chimau")
        add(stem + (voiced ? "じゃ" : "ちゃ"), dict, [], rout, "-te wa")
        add(stem + (voiced ? "どく" : "とく"), dict, ["v5"], rout, "-te oku")
        add(stem + (voiced ? "どる" : "とる"), dict, ["v5"], rout, "-te oru")
        for (aux, rin, reason) in teAux { add(te + aux, dict, rin, rout, reason) }
    }

    private func build() {
        // Godan: dict ending, i, a, e, o, te
        let godan: [(String, String, String, String, String, String)] = [
            ("う", "い", "わ", "え", "お", "って"), ("く", "き", "か", "け", "こ", "いて"),
            ("ぐ", "ぎ", "が", "げ", "ご", "いで"), ("す", "し", "さ", "せ", "そ", "して"),
            ("つ", "ち", "た", "て", "と", "って"), ("ぬ", "に", "な", "ね", "の", "んで"),
            ("ぶ", "び", "ば", "べ", "ぼ", "んで"), ("む", "み", "ま", "め", "も", "んで"),
            ("る", "り", "ら", "れ", "ろ", "って"),
        ]
        for (d, i, a, e, o, te) in godan {
            let v5 = ["v5"]
            for (suf, rin, reason) in stemSuffixes { add(i + suf, d, rin, v5, reason) }
            add(a + "ない", d, ["adj-i"], v5, "negative")
            add(a + "ず", d, [], v5, "negative"); add(a + "ずに", d, [], v5, "without")
            add(a + "ぬ", d, [], v5, "negative"); add(a + "ん", d, [], v5, "negative")
            add(a + "なきゃ", d, [], v5, "must"); add(a + "なくちゃ", d, [], v5, "must")
            add(a + "れる", d, ["v1"], v5, "passive")
            add(a + "せる", d, ["v1"], v5, "causative"); add(a + "す", d, ["v5"], v5, "causative")
            add(a + "せられる", d, ["v1"], v5, "causative passive"); add(a + "される", d, ["v1"], v5, "causative passive")
            add(e + "る", d, ["v1"], v5, "potential")
            add(e + "ば", d, [], v5, "conditional"); add(e + "ゃ", d, [], v5, "conditional")
            add(e, d, [], v5, "imperative")
            add(o + "う", d, [], v5, "volitional"); add(o + "っか", d, [], v5, "volitional")
            teForms(te, dict: d, rout: v5)
        }
        // 行く / いく irregular te-form
        teForms("行って", dict: "行く", rout: ["v5"])
        teForms("いって", dict: "いく", rout: ["v5"])
        // Honorific -aru verbs: いらっしゃる→いらっしゃい(ます), ください, なさい
        for (suf, rin, reason) in stemSuffixes { add("い" + suf, "る", rin, ["v5"], reason) }
        add("い", "る", [], ["v5"], "imperative")

        // Ichidan
        let v1 = ["v1"]
        for (suf, rin, reason) in stemSuffixes { add(suf, "る", rin, v1, reason) }
        add("ない", "る", ["adj-i"], v1, "negative")
        add("ず", "る", [], v1, "negative"); add("ずに", "る", [], v1, "without")
        add("ぬ", "る", [], v1, "negative"); add("ん", "る", [], v1, "negative")
        add("なきゃ", "る", [], v1, "must"); add("なくちゃ", "る", [], v1, "must")
        add("られる", "る", ["v1"], v1, "passive/potential"); add("れる", "る", ["v1"], v1, "potential")
        add("させる", "る", ["v1"], v1, "causative"); add("さす", "る", ["v5"], v1, "causative")
        add("させられる", "る", ["v1"], v1, "causative passive")
        add("れば", "る", [], v1, "conditional"); add("りゃ", "る", [], v1, "conditional")
        add("ろ", "る", [], v1, "imperative"); add("よ", "る", [], v1, "imperative")
        add("よう", "る", [], v1, "volitional"); add("よっか", "る", [], v1, "volitional")
        teForms("て", dict: "る", rout: v1)

        // する
        let vs = ["vs"]
        for (suf, rin, reason) in stemSuffixes { add("し" + suf, "する", rin, vs, reason) }
        add("しない", "する", ["adj-i"], vs, "negative"); add("せず", "する", [], vs, "negative")
        add("せずに", "する", [], vs, "without"); add("せん", "する", [], vs, "negative"); add("せぬ", "する", [], vs, "negative")
        add("しなきゃ", "する", [], vs, "must"); add("しなくちゃ", "する", [], vs, "must")
        add("される", "する", ["v1"], vs, "passive"); add("させる", "する", ["v1"], vs, "causative")
        add("させられる", "する", ["v1"], vs, "causative passive"); add("できる", "する", ["v1"], vs, "potential")
        add("すれば", "する", [], vs, "conditional"); add("すりゃ", "する", [], vs, "conditional")
        add("しろ", "する", [], vs, "imperative"); add("せよ", "する", [], vs, "imperative")
        add("しよう", "する", [], vs, "volitional"); add("しよっか", "する", [], vs, "volitional")
        teForms("して", dict: "する", rout: vs)

        // 来る
        let vk = ["vk"]
        for (k, stem, neg) in [("くる", "き", "こ"), ("来る", "来", "来")] {
            for (suf, rin, reason) in stemSuffixes { add(stem + suf, k, rin, vk, reason) }
            add(neg + "ない", k, ["adj-i"], vk, "negative"); add(neg + "ず", k, [], vk, "negative")
            add(neg + "ん", k, [], vk, "negative")
            add(neg + "られる", k, ["v1"], vk, "passive/potential"); add(neg + "れる", k, ["v1"], vk, "potential")
            add(neg + "させる", k, ["v1"], vk, "causative")
            add(String(k.dropLast()) + "れば", k, [], vk, "conditional")
            add(neg + "い", k, [], vk, "imperative"); add(neg + "よう", k, [], vk, "volitional")
            teForms(stem + "て", dict: k, rout: vk)
        }

        // i-adjectives
        let ai = ["adj-i"]
        add("く", "い", [], ai, "adverb"); add("くて", "い", [], ai, "te"); add("かった", "い", [], ai, "past")
        add("くない", "い", ["adj-i"], ai, "negative"); add("ければ", "い", [], ai, "conditional")
        add("けりゃ", "い", [], ai, "conditional"); add("きゃ", "い", [], ai, "conditional")
        add("くちゃ", "い", [], ai, "-te wa"); add("かったら", "い", [], ai, "conditional")
        add("かったり", "い", [], ai, "-tari"); add("かろう", "い", [], ai, "volitional")
        add("さ", "い", [], ai, "noun"); add("そう", "い", [], ai, "seemingly"); add("すぎる", "い", ["v1"], ai, "too")
        add("くなる", "い", ["v5"], ai, "become"); add("くする", "い", ["vs"], ai, "make"); add("げ", "い", [], ai, "-ge")
        add("き", "い", [], ai, "attributive"); add("くも", "い", [], ai, "-ku mo")
        // いい → よい conjugations
        add("よく", "いい", [], ai, "adverb"); add("よくて", "いい", [], ai, "te"); add("よかった", "いい", [], ai, "past")
        add("よくない", "いい", ["adj-i"], ai, "negative"); add("よければ", "いい", [], ai, "conditional")
        // Polite copula forms after adjectives/verbs: ～です, ～でした
        add("です", "", [], [], "polite")
        add("でした", "", [], [], "polite past")
    }
}
