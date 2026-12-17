import Foundation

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
    var level: Int?                  // rank on the pack's level scale (higher = easier), nil if not on its lists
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
    static func words(learn: [Cue], support: [Cue]?) -> [EpisodeWord] {
        let cands = Languages.pack.vocabCandidates(learn, known: [], limit: .max, includeBasic: Languages.learnerLevel.includesBasics, hideEasy: false)
        return cands.compactMap { c -> EpisodeWord? in
            guard let ci = c.cues.first else { return nil }
            let cue = learn[ci]
            return EpisodeWord(id: c.id, word: c.headword, reading: c.reading == c.headword ? nil : c.reading,
                               gloss: c.glosses.prefix(2).joined(separator: "; "), forms: c.forms, common: c.common, count: c.count,
                               first: VocabExample(learn: EpisodeVocab.clean(cue.text), support: EpisodeVocab.english(for: cue, in: support), start: cue.start),
                               level: c.level)
        }
        .sorted { $0.first.start != $1.first.start ? $0.first.start < $1.first.start : $0.id < $1.id }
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
    private static var dir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DualSubPlayer")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// One file per learning language: lookups.<code>.json.
    private static var url: URL { dir.appendingPathComponent("lookups.\(Languages.learning).json") }
    /// Lookups saved before languages were configurable were all Japanese.
    static func migrate() {
        let old = dir.appendingPathComponent("lookups.json"), new = dir.appendingPathComponent("lookups.ja.json")
        if FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: new.path) {
            try? FileManager.default.copyItem(at: old, to: new)
        }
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
            let line = selection?.line ?? learnLine ?? ""
            let cue = tracks[.learn]?.cues.first { EpisodeVocab.clean($0.text) == EpisodeVocab.clean(line) }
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

