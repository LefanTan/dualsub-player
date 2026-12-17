import Foundation

// MARK: - Japanese
//
// Everything Japanese-specific: JMdict lookups with deinflection (JMDict.swift), furigana, JLPT levels
// (Resources/jlpt.tsv), the vocabulary filters for Episode Prep, the grammar detectors, VOICEVOX and prompt notes.

final class JapanesePack: LanguagePack {
    let info = Languages.info("ja")

    func isLearningChar(_ c: Character) -> Bool { Self.isJapanese(c) }

    /// Japanese if the text has a meaningful share of kana/kanji.
    func looksLike(_ sample: String) -> Bool {
        var cjk = 0, latin = 0
        for u in sample.unicodeScalars {
            if (0x3040...0x30FF).contains(u.value) || (0x4E00...0x9FFF).contains(u.value) { cjk += 1 }
            else if u.properties.isAlphabetic { latin += 1 }
        }
        return cjk * 3 > latin
    }

    func cleanSubtitle(_ s: String) -> String {
        // Netflix-style inline readings, e.g. 奴(やつ)ら → 奴ら (the app shows its own furigana).
        s.replacingOccurrences(of: "(?<=[\\p{Han}々〆ヶ])[(（][\\p{Hiragana}ー]+[)）]", with: "", options: .regularExpression)
            // Arrows used by some TV subs.
            .replacingOccurrences(of: "➡", with: "")
    }

    func tokenize(_ line: String) -> [WordToken] { JMDict.tokenize(line) }

    var dictionary: LanguageDictionary? { JMDict.shared.isAvailable ? JMDict.shared : nil }
    func reading(of text: String) -> String? { JMDict.reading(of: text) }
    var readingName: String? { "Furigana" }

    var levelScaleName: String? { JLPT.isAvailable ? "JLPT" : nil }
    func level(_ word: String, reading: String?) -> Int? { JLPT.level(word, reading: reading) }
    func levelLabel(_ rank: Int) -> String { "N\(rank)" }
    let learnerLevels: [LearnerLevel] = [
        LearnerLevel(id: "beginner", label: "Beginner", short: "Beginner",
                     promptDescription: "a beginner who knows kana and only the most basic words and grammar", includesBasics: true),
        LearnerLevel(id: "n5", label: "N5 (knows the basics)", short: "N5", promptDescription: "comfortable with JLPT N5 basics", easyFrom: 5),
        LearnerLevel(id: "n4", label: "N4", short: "N4",
                     promptDescription: "comfortable with JLPT N4 vocabulary and grammar; skip anything at N5 or N4", easyFrom: 4),
        LearnerLevel(id: "n3", label: "N3", short: "N3", promptDescription: "comfortable with JLPT N3; skip anything at N3 or easier", easyFrom: 3),
        LearnerLevel(id: "n2", label: "N2 or above", short: "N2+",
                     promptDescription: "upper-intermediate, comfortable with JLPT N2; pick only N1-level, rare, slang, dialect or specialised items",
                     easyFrom: 2),
    ]
    var defaultLearnerLevel: String { "n5" }

    var hasNaturalVoice: Bool { true }
    let preferredVoices = ["Kyoko", "Otoya"]
    let spaceSeparated = false
    let webDictionary = (name: "jisho.org", url: "https://jisho.org/search/")
    var sampleSentence: String { "今日はいい天気ですね。" }
    var dataDescription: String {
        let mb = JMDict.locate().flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int }.map { $0 / 1_000_000 }
        return "JMdict dictionary\(mb.map { " (\($0) MB)" } ?? "") and JLPT word lists, included with the app. Furigana, conjugation-aware lookup, JLPT levels, grammar pre-scan, VOICEVOX voices."
    }

    let promptValues: [String: String] = [
        "REGISTERS": "casual, rough, childish, feminine, Kansai, polite",
        "GRAMMAR_ORDER": "conjugations, contractions, particles incl. sentence-final ones like わ/ぞ/よ/ね, set phrases",
        "READING": " (hiragana reading)",
        "NAMES": "Keep names as names, and honorific-based nicknames when they carry meaning.",
        "LEVELS": "N5, N4, N3, N2, N1",
        "CANDIDATE_FIELDS": "dictionary form, reading, how often it appears, whether JMdict marks it common, its JLPT level if any, dictionary glosses, the cues it appears in",
        "GRAMMAR_PREFER": "casual contractions (〜てる, 〜ちゃう, 〜なきゃ…), rough / childish / feminine / dialect speech markers, conditionals, passive and causative, set patterns and sentence-final particles whose nuance matters",
        "GRAMMAR_SKIP": "です/ます, plain past, は/が/を, 〜たい",
        "PATTERN_EG": ", e.g. 〜ちゃう / 〜ちゃった",
        "FORMATION_EG": ", e.g. \"て-form + しまう → 〜ちゃう (で → 〜じゃう)\"",
        "REGISTER_WORDS": "casual, rough, childish, feminine, polite, formal, dialect or neutral",
    ]

    // MARK: Characters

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

    // MARK: Episode Prep candidates

    func vocabCandidates(_ learn: [Cue], known: Set<String>, limit: Int, includeBasic: Bool, hideEasy: Bool) -> [EpisodeVocab.Candidate] {
        typealias S = JapanesePack
        let level = Languages.learnerLevel
        guard let dict = Optional(JMDict.shared), dict.isAvailable else { return [] }
        var byID: [Int: EpisodeVocab.Candidate] = [:]
        for (ci, cue) in learn.enumerated() {
            let line = EpisodeVocab.clean(cue.text)
            let chars = Array(line)
            var covered = 0
            for tok in JMDict.tokenize(line) where tok.isWord {
                guard tok.offset >= covered, tok.text.contains(where: S.isJapanese) else { continue }
                let (len, results) = dict.scan(String(chars[tok.offset...]), includeShorter: false)
                guard len > 0, let r = results.first else { continue }
                covered = tok.offset + len
                let e = r.entry
                var head = r.headword
                if e.pos.allSatisfy({ S.functionPOS.contains($0) }) { continue }
                // Kana text read as a rare kanji word (える→得る, かめ→甕) is almost always a mis-split.
                let surface = r.matched, usuallyKana = e.senses.first?.m?.contains("uk") == true
                if !surface.contains(where: S.isKanji), !e.kanji.isEmpty, !usuallyKana { continue }
                // Set phrases built on S.basic words (何を…, 此処に, もう少しで) are grammar, not vocab.
                if e.pos.allSatisfy({ $0 == "exp" || S.functionPOS.contains($0) }), head.filter(S.isKanji).count <= 1 { continue }
                // Show kana-written words in kana (うさぎ, not 兎).
                if !surface.contains(where: S.isKanji), usuallyKana { head = r.term }
                let forms = Set(e.kanji + e.kana)
                if !includeBasic, !S.basic.isDisjoint(with: [head, r.term]) { continue }
                if !known.isDisjoint(with: forms) { continue }
                if hideEasy, !includeBasic, level.isEasy(JLPT.level(head, reading: r.reading)) { continue }   // below the learner's level
                if len == 1 && S.isKanaOnly(head) { continue }
                if !includeBasic, e.common && S.isKanaOnly(head) && head.count <= 3 { continue }   // ほら, よし, だめ…
                var c = byID[e.id] ?? EpisodeVocab.Candidate(id: e.id, headword: head, reading: r.reading,
                                                glosses: Array((e.senses.first?.g ?? []).prefix(3)) + (e.senses.dropFirst().first?.g.prefix(1) ?? []),
                                                pos: e.pos, common: e.common, forms: forms,
                                                weight: head.contains(where: S.isKanji) ? 1.25 : 1.0)
                c.count += 1
                if c.cues.last != ci { c.cues.append(ci) }
                byID[e.id] = c
            }
        }
        return byID.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }.prefix(limit).map { $0 }
    }

    // MARK: Grammar

    /// (label, regex) hints for the pre-scan; counts only guide Claude, which reads the whole script.
    static let grammarRegexes: [(String, String)] = [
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

    func grammarPreScan(_ learn: [Cue]) -> [EpisodeGrammar.Candidate] {
        let lines = learn.map { EpisodeVocab.clean($0.text) }
        var out: [EpisodeGrammar.Candidate] = []
        for (label, re) in Self.grammarRegexes {
            guard let rx = try? NSRegularExpression(pattern: re) else { continue }
            var c = EpisodeGrammar.Candidate(label: label, count: 0, cues: [])
            for (i, l) in lines.enumerated() {
                let n = rx.numberOfMatches(in: l, range: NSRange(l.startIndex..., in: l))
                if n > 0 { c.count += n; c.cues.append(i) }
            }
            if c.count > 0 { out.append(c) }
        }
        return out.sorted { $0.count > $1.count }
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
    func grammarPatterns(_ learn: [Cue], support support: [Cue]?) -> [PatternHit] {
        typealias S = JapanesePack
        let showBasic = Languages.learnerLevel.includesBasics
        var hits: [String: [(cue: Int, hit: String)]] = [:]
        func add(_ label: String, _ cue: Int, _ hit: String) {
            if hits[label]?.last?.cue == cue { return }
            hits[label, default: []].append((cue, hit))
        }
        let dict = JMDict.shared
        let lines = learn.map { EpisodeVocab.clean($0.text) }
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
                    guard isVerbOrAdj, r.matched.count >= 3 || r.reasons.count > 1 || r.matched.contains(where: S.isKanji) else { continue }
                    for reason in r.reasons where showBasic || !S.basicReasons.contains(reason) {
                        add(S.reasonLabels[reason] ?? reason, ci, r.matched)
                    }
                }
            }
            // The regex pre-scan only for patterns the deinflector can't see (it is precise; the regexes are rough hints).
            for (label, re) in S.grammarRegexes where S.regexSame[label] == nil {
                guard let rx = try? NSRegularExpression(pattern: re),
                      let m = rx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let r = Range(m.range, in: line) else { continue }
                add(S.regexSame[label] ?? label, ci, String(line[r]))
            }
        }
        return hits.map { label, list in
            let sorted = list.sorted { $0.cue < $1.cue }
            var unique: [(cue: Int, hit: String)] = []
            for h in sorted where unique.last?.cue != h.cue { unique.append(h) }
            let ex = unique.prefix(3).map { h in
                VocabExample(learn: lines[h.cue], support: EpisodeVocab.english(for: learn[h.cue], in: support), start: learn[h.cue].start, hit: h.hit)
            }
            return PatternHit(label: label, count: unique.count, examples: ex)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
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

