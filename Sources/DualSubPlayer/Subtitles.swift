import Foundation

/// A subtitle role: the language being learned (top line) or the support language (bottom line).
/// Raw values are the saved names from when the roles were fixed to Japanese and English.
enum SubLang: String, CaseIterable, Identifiable {
    case learn = "ja", support = "en"
    var id: String { rawValue }
    var info: LanguageInfo { self == .learn ? Languages.learningInfo : Languages.supportInfo }
    var label: String { info.name }
}

struct Cue: Equatable {
    var start: Double
    var end: Double
    var text: String
}

struct SubtitleTrack {
    var label: String
    var cues: [Cue]          // sorted by start

    func active(at t: Double) -> [Cue] {
        // Cues are sorted by start; a cue is visible when start <= t < end.
        var lo = 0, hi = cues.count
        while lo < hi { let mid = (lo + hi) / 2; if cues[mid].start <= t { lo = mid + 1 } else { hi = mid } }
        var out: [Cue] = []
        var i = lo - 1
        while i >= 0 && t - cues[i].start < 60 {
            if cues[i].end > t { out.append(cues[i]) }
            i -= 1
        }
        return out.reversed()
    }

    func text(at t: Double) -> String? {
        let a = active(at: t)
        if a.isEmpty { return nil }
        var seen = Set<String>()
        return a.map(\.text).filter { seen.insert($0).inserted }.joined(separator: "\n")
    }
}

enum SubtitleParser {
    static let extensions: Set<String> = ["srt", "ass", "ssa", "vtt"]

    static func load(url: URL, lang: SubLang?) throws -> SubtitleTrack {
        let data = try Data(contentsOf: url)
        let text = decode(data)
        return parse(text: text, ext: url.pathExtension.lowercased(), lang: lang, label: url.lastPathComponent)
    }

    static func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .shiftJIS) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(text raw: String, ext: String, lang: SubLang?, label: String) -> SubtitleTrack {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var cues: [Cue]
        switch ext {
        case "ass", "ssa": cues = parseASS(text, lang: lang)
        case "vtt": cues = parseSRT(text, vtt: true)
        default:
            cues = text.contains("[Events]") ? parseASS(text, lang: lang) : parseSRT(text, vtt: false)
        }
        cues = cues.map { c in var c = c; c.text = normalize(c.text, lang: lang); return c }
            .filter { !$0.text.isEmpty && $0.end > $0.start }
        cues.sort { $0.start < $1.start }
        // Drop exact duplicates (layered karaoke/typesetting effects)
        var out: [Cue] = []
        for c in cues where !(out.last.map { $0 == c } ?? false) { out.append(c) }
        return SubtitleTrack(label: label, cues: out)
    }

    static func normalize(_ s: String, lang: SubLang?) -> String {
        var t = s
        // Halfwidth Japanese punctuation/katakana → fullwidth
        if t.unicodeScalars.contains(where: { (0xFF61...0xFF9F).contains($0.value) }) {
            var r = ""
            for ch in t {
                if let u = ch.unicodeScalars.first, (0xFF61...0xFF9F).contains(u.value) {
                    r += String(ch).precomposedStringWithCompatibilityMapping
                } else { r.append(ch) }
            }
            t = r.precomposedStringWithCanonicalMapping
        }
        if lang != .support { t = Languages.pack.cleanSubtitle(t) }   // the learning language's own clean-up
        let lines = t.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    static func time(_ s: Substring) -> Double? {
        let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var v = 0.0
        for p in parts { guard let d = Double(p) else { return nil }; v = v * 60 + d }
        return v
    }

    static func parseSRT(_ text: String, vtt: Bool) -> [Cue] {
        var cues: [Cue] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if let r = line.range(of: "-->") {
                let a = time(line[..<r.lowerBound])
                let after = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                let b = time(Substring(after.split(separator: " ").first ?? ""))
                var body: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    // A following "N" index line without blank separator is rare; tolerate it.
                    if i + 1 < lines.count, lines[i + 1].contains("-->"), Int(lines[i].trimmingCharacters(in: .whitespaces)) != nil { break }
                    body.append(lines[i]); i += 1
                }
                if let a, let b {
                    cues.append(Cue(start: a, end: b, text: stripTags(body.joined(separator: "\n"))))
                }
            } else { i += 1 }
        }
        return cues
    }

    static func stripTags(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
        return t
    }

    /// Styles whose lines are not spoken dialogue: songs, romaji, signs and titles.
    static let excludedStyle = try! NSRegularExpression(
        pattern: "(^|[^a-z])(op|ed)([^a-z]|$)|opening|ending|romaji|kara|lyric|song|insert|sign|typeset|title|logo|credit|staff|note|eyecatch|preview|next ?ep",
        options: [.caseInsensitive])

    static func isExcludedStyle(_ name: String) -> Bool {
        excludedStyle.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    static func cleanASSText(_ s: String) -> String? {
        if s.range(of: "\\\\p[1-9]", options: .regularExpression) != nil { return nil } // vector drawing
        var t = s.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        return t
    }

    static func parseASS(_ text: String, lang: SubLang?) -> [Cue] {
        var cues: [Cue] = []
        var inEvents = false
        var format = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { inEvents = trimmed.lowercased() == "[events]"; continue }
            guard inEvents else { continue }
            if trimmed.lowercased().hasPrefix("format:") {
                format = trimmed.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard trimmed.hasPrefix("Dialogue:") else { continue }
            let body = trimmed.dropFirst(9)
            let fields = body.split(separator: ",", maxSplits: format.count - 1, omittingEmptySubsequences: false)
            guard fields.count == format.count else { continue }
            func f(_ k: String) -> String { format.firstIndex(of: k).map { String(fields[$0]).trimmingCharacters(in: .whitespaces) } ?? "" }
            guard let a = time(Substring(f("start"))), let b = time(Substring(f("end"))) else { continue }
            if isExcludedStyle(f("style")) { continue }
            let effect = f("effect").lowercased()
            if effect.contains("karaoke") || effect.hasPrefix("banner") || effect.hasPrefix("scroll") { continue }
            guard let t = cleanASSText(String(fields[format.count - 1])) else { continue }
            cues.append(Cue(start: a, end: b, text: t))
        }
        return cues
    }

    /// The learning-language role if the text looks like the learning language, else support.
    static func guessLanguage(_ track: SubtitleTrack) -> SubLang {
        let sample = track.cues.prefix(200).map(\.text).joined()
        return Languages.pack.looksLike(sample) ? .learn : .support
    }

    /// Role for a language code: learning, support, or nil for any other language.
    static func role(forCode code: String?) -> SubLang? {
        guard let code else { return nil }
        if code == Languages.learning { return .learn }
        if code == Languages.support { return .support }
        return nil
    }

    // MARK: - Sidecar detection

    struct Sidecar: Hashable { var url: URL; var lang: SubLang }

    /// Finds `<base>.ja.srt`, `<base>.eng.ass`, `<base>.srt`… next to `video`.
    static func sidecars(for video: URL, in listing: [URL]) -> [Sidecar] {
        let base = video.deletingPathExtension().lastPathComponent
        var out: [Sidecar] = []
        for url in listing where extensions.contains(url.pathExtension.lowercased()) {
            let name = url.deletingPathExtension().lastPathComponent
            if name == base {
                if let track = try? load(url: url, lang: nil) { out.append(Sidecar(url: url, lang: guessLanguage(track))) }
                continue
            }
            guard name.hasPrefix(base + ".") else { continue }
            let tags = name.dropFirst(base.count + 1).lowercased().split(whereSeparator: { ".-_ ".contains($0) }).map(String.init)
            let codes = tags.compactMap(Languages.code(forExactTag:))
            if codes.contains(Languages.learning) { out.append(Sidecar(url: url, lang: .learn)) }
            else if codes.contains(Languages.support) { out.append(Sidecar(url: url, lang: .support)) }
            else if !codes.isEmpty { continue }   // a subtitle in some other language
            else if let track = try? load(url: url, lang: nil) { out.append(Sidecar(url: url, lang: guessLanguage(track))) }
        }
        // Prefer ASS over SRT over VTT for the same language? Keep: srt, ass, vtt by name order
        return out.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }
}

/// Subtitle tracks embedded in an MKV.
struct EmbeddedSubtitle: Identifiable, Hashable {
    var id: Int { trackNumber }
    var trackNumber: Int
    var language: String
    var name: String
    var codec: String
    var lang: SubLang? {
        SubtitleParser.role(forCode: Languages.code(forTag: language))
    }
    var label: String { "Embedded #\(trackNumber) \(language)\(name.isEmpty ? "" : " – \(name)")" }

    static let textCodecs: Set<String> = ["S_TEXT/ASS", "S_TEXT/SSA", "S_ASS", "S_SSA", "S_TEXT/UTF8", "S_TEXT/WEBVTT"]

    static func list(_ url: URL) -> [EmbeddedSubtitle] {
        guard url.pathExtension.lowercased() == "mkv" || url.pathExtension.lowercased() == "webm",
              let mkv = try? MKVFile(url: url, indexFrames: false) else { return [] }
        return mkv.tracks.filter { $0.isSubtitle && textCodecs.contains($0.codecID) }
            .map { EmbeddedSubtitle(trackNumber: $0.number, language: $0.language, name: $0.name, codec: $0.codecID) }
    }

    /// Audio track languages of an MKV/WebM ("jpn", "eng"…), skipping "und".
    static func audioLanguages(_ url: URL) -> [String] {
        guard url.pathExtension.lowercased() == "mkv" || url.pathExtension.lowercased() == "webm",
              let mkv = try? MKVFile(url: url, indexFrames: false) else { return [] }
        return mkv.tracks.filter { $0.isAudio && $0.language != "und" }.map(\.language)
    }

    func load(from url: URL) throws -> SubtitleTrack {
        let mkv = try MKVFile(url: url, indexFrames: true, onlyTracks: [trackNumber])
        let isASS = codec.contains("ASS") || codec.contains("SSA")
        var cues: [Cue] = []
        var lines: [String] = []
        for f in mkv.frames where f.track == trackNumber {
            let text = SubtitleParser.decode(mkv.payload(f))
            let start = Double(f.pts) / 1e9
            let end = start + Double(f.duration) / 1e9
            if isASS {
                // ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text
                let parts = text.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
                guard parts.count == 9 else { continue }
                lines.append("Dialogue: \(parts[1]),\(fmt(start)),\(fmt(end)),\(parts[2]),\(parts[3]),\(parts[4]),\(parts[5]),\(parts[6]),\(parts[7]),\(parts[8])")
            } else {
                cues.append(Cue(start: start, end: end, text: SubtitleParser.stripTags(text)))
            }
        }
        if isASS {
            let doc = "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n" + lines.joined(separator: "\n")
            return SubtitleParser.parse(text: doc, ext: "ass", lang: lang, label: label)
        }
        var t = SubtitleParser.parse(text: "", ext: "srt", lang: lang, label: label)
        t.cues = cues.map { var c = $0; c.text = SubtitleParser.normalize(c.text, lang: lang); return c }
            .filter { !$0.text.isEmpty }.sorted { $0.start < $1.start }
        return t
    }

    private func fmt(_ t: Double) -> String {
        let cs = Int((t * 100).rounded())
        return String(format: "%d:%02d:%02d.%02d", cs / 360000, (cs / 6000) % 60, (cs / 100) % 60, cs % 100)
    }
}
