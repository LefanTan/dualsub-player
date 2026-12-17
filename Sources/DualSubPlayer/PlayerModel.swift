import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct VideoItem: Identifiable, Hashable {
    var id: URL { url }
    var url: URL
    var name: String { url.deletingPathExtension().lastPathComponent }
    var sidecars: [SubtitleParser.Sidecar]
    var hasLearn: Bool { sidecars.contains { $0.lang == .learn } }
    var hasSupport: Bool { sidecars.contains { $0.lang == .support } }
}

/// Where a language's subtitles currently come from.
enum SubtitleSource: Hashable {
    case none
    case file(URL)
    case embedded(Int)

    var tag: String {
        switch self {
        case .none: return "none"
        case .file(let u): return "file:" + u.path
        case .embedded(let n): return "emb:\(n)"
        }
    }
}

struct Selection: Equatable {
    var line: String
    var lineIndex: Int        // which row of a multi-line cue
    var start: Int            // character offset within the row
    var length: Int
}

@MainActor
final class PlayerModel: ObservableObject {
    static let shared = PlayerModel()

    static let videoExtensions: Set<String> = ["mkv", "mp4", "m4v", "mov", "webm", "avi"]

    let player = AVPlayer()
    @Published var folder: URL?
    @Published var showShortcuts = false
    @Published var videos: [VideoItem] = []
    @Published var current: VideoItem?
    @Published var status: String?
    @Published var progress: Double?
    @Published var errorMessage: String?
    @Published var isPlaying = false
    @Published var duration: Double = 0
    @Published var time: Double = 0

    // Subtitles
    @Published var tracks: [SubLang: SubtitleTrack] = [:]
    @Published var sources: [SubLang: SubtitleSource] = [.learn: .none, .support: .none]
    @Published var embedded: [EmbeddedSubtitle] = []
    @Published var learnLine: String?
    @Published var supportLine: String?

    // Lookup
    @Published var selection: Selection?
    @Published var lookupQuery: String = ""
    @Published var results: [LookupResult] = []
    @Published var showFurigana = false

    // Settings (persisted)
    @AppStorage("showJA") var showLearn = true { willSet { objectWillChange.send() } }
    @AppStorage("showEN") var showSupport = true { willSet { objectWillChange.send() } }
    // Timing offsets are per video (saved in UserDefaults "offsets").
    @Published var learnOffsetMs = 0
    @Published var supportOffsetMs = 0
    @Published var offsetNote: String?          // e.g. "Auto-aligned −1.20 s"
    @Published var isAligning = false
    @AppStorage("autoAlign") var autoAlign = true { willSet { objectWillChange.send() } }
    @AppStorage("jaFontSize") var learnFontSize = 30.0 { willSet { objectWillChange.send() } }
    @AppStorage("enFontSize") var supportFontSize = 17.0 { willSet { objectWillChange.send() } }
    @AppStorage("pauseOnHover") var pauseOnHover = true { willSet { objectWillChange.send() } }
    @AppStorage("lookupOnHover") var lookupOnHover = false { willSet { objectWillChange.send() } }
    @AppStorage("autoplayNext") var autoplayNext = true { willSet { objectWillChange.send() } }

    // AI
    @Published var explainState: ExplainState?
    @Published var translation: TranslationProgress?
    @Published var lastTranslationSummary: String?
    @Published var aiUsageTotal = ClaudeClient.Usage()
    @AppStorage("autoTranslate") var autoTranslate = false { willSet { objectWillChange.send() } }
    @AppStorage("prefetchExplain") var prefetchExplain = false { willSet { objectWillChange.send() } }
    /// Running Explain requests by cache key, and their text so far (shared by Explain and prefetch).
    var explainJobs: [String: Task<Void, Never>] = [:]
    var explainPartial: [String: String] = [:]
    var prefetchKey: String?
    var translateTask: Task<Void, Never>?
    // Episode vocab
    @Published var vocabState: VocabState?
    @Published var knownWords: Set<String> = EpisodeVocab.knownWords()
    /// Words looked up in the current episode (Episode Prep's Review tab).
    @Published var lookedUp: [LookedUpWord] = []
    /// Episode Prep's tab when it was last closed (V reopens it there, e.g. after an Explain from the Grammar tab).
    var lastPrepTab: PrepTab = .vocab
    @AppStorage("prepareVocabNext") var prepareVocabNext = false { willSet { objectWillChange.send() } }
    var vocabTask: Task<Void, Never>?
    var grammarTask: Task<Void, Never>?
    @Published var knownGrammar: Set<String> = EpisodeGrammar.knownGrammar()
    var originalClipToken: UUID?
    private(set) var lastLearnLine: String?

    private var timeObserver: Any?
    private var cancellables: Set<AnyCancellable> = []
    private var pausedByHover = false
    private var loadToken = UUID()
    private var lastSave = Date.distantPast

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] s in
            guard let self else { return }
            let wasPlaying = self.isPlaying
            self.isPlaying = s != .paused
            if wasPlaying && !self.isPlaying { self.didPause() }
            if !wasPlaying && self.isPlaying && !self.lookupOnHover && self.lookupOpen { self.closeLookup() }   // resuming dismisses the lookup card
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: RunLoop.main).sink { [weak self] n in
            guard let self, (n.object as? AVPlayerItem) === self.player.currentItem else { return }
            self.savePosition(force: true, value: 0)
            if self.autoplayNext { self.playAdjacent(1) }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.savePosition(force: true) }
        }.store(in: &cancellables)
    }

    func restoreLastFolder() {
        guard folder == nil, let path = UserDefaults.standard.string(forKey: "lastFolder") else { return }
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            open(folder: url, select: UserDefaults.standard.string(forKey: "lastVideo").map { URL(fileURLWithPath: $0) }, autoplay: false)
        }
    }

    // MARK: - Folder & playlist

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, .movie, .video, .mpeg4Movie, UTType(filenameExtension: "mkv") ?? .movie]
        panel.message = "Choose a folder of videos (or a single video)"
        if panel.runModal() == .OK, let url = panel.url { open(url: url) }
    }

    func open(url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue { open(folder: url, select: nil, autoplay: false) }
        else if Self.videoExtensions.contains(url.pathExtension.lowercased()) {
            open(folder: url.deletingLastPathComponent(), select: url, autoplay: true)
        } else if SubtitleParser.extensions.contains(url.pathExtension.lowercased()) {
            loadSubtitle(url: url, lang: nil)
        }
    }

    func open(folder: URL, select: URL?, autoplay: Bool) {
        let listing = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let vids = listing.filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        // This folder's language pair (its own, else the app default), then a suggestion when its subtitle files
        // are named for another language.
        Languages.folderPair = Languages.pair(forFolder: folder.path)
        knownWords = EpisodeVocab.knownWords()
        languageSuggestion = nil
        if Languages.folderPair == nil {
            let found = Languages.detect(fileNames: listing.map(\.lastPathComponent),
                                         videoBases: vids.map { $0.deletingPathExtension().lastPathComponent })
            languageSuggestion = Languages.suggestion(found: found, current: Languages.currentPair)
        }
        self.folder = folder
        self.videos = vids.map { VideoItem(url: $0, sidecars: SubtitleParser.sidecars(for: $0, in: listing)) }
        UserDefaults.standard.set(folder.path, forKey: "lastFolder")
        if let select, let item = videos.first(where: { $0.url.standardizedFileURL == select.standardizedFileURL }) {
            play(item, autoplay: autoplay)
        } else if videos.isEmpty {
            errorMessage = "No videos found in \(folder.lastPathComponent)"
        }
    }

    // MARK: - Language pair

    /// A detected language pair for this folder, shown as a banner until accepted or dismissed.
    @Published var languageSuggestion: Languages.Pair?

    /// Embedded subtitle and audio track languages of the playing video, when the folder has no pair of its own
    /// and none of them is the learning language.
    func suggestFromTracks(_ tags: [String]) {
        guard let folder, Languages.pair(forFolder: folder.path) == nil, languageSuggestion == nil else { return }
        var counts: [String: Int] = [:]
        for c in tags.compactMap(Languages.code(forTag:)) { counts[c, default: 0] += 1 }
        let found = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        languageSuggestion = Languages.suggestion(found: found, current: Languages.currentPair)
    }

    /// Uses `pair` for the open folder (nil: the app default) and reloads it with the new roles.
    func setFolderPair(_ pair: Languages.Pair?) {
        languageSuggestion = nil
        guard let folder else { return }
        Languages.setPair(pair, forFolder: folder.path)
        objectWillChange.send()
        open(folder: folder, select: current?.url, autoplay: false)
    }

    /// After the default pair changes in Settings: reload what depends on it.
    func languagesChanged() {
        knownWords = EpisodeVocab.knownWords()
        objectWillChange.send()
        if let folder { open(folder: folder, select: current?.url, autoplay: false) }
    }

    /// Keeps the default pair for this folder and stops suggesting.
    func dismissLanguageSuggestion() {
        languageSuggestion = nil
        if let folder { Languages.setPair(Languages.defaultPair, forFolder: folder.path) }
    }

    func playAdjacent(_ delta: Int) {
        guard let current, let i = videos.firstIndex(of: current) else { return }
        let j = i + delta
        if videos.indices.contains(j) { play(videos[j], autoplay: true) }
    }

    func play(_ item: VideoItem, autoplay: Bool = true) {
        savePosition(force: true)
        current = item
        lookedUp = LookupLog.words(for: item.url)
        UserDefaults.standard.set(item.url.path, forKey: "lastVideo")
        errorMessage = nil
        closeLookup()
        closeExplain()
        closeVocab()
        player.replaceCurrentItem(with: nil)
        tracks = [:]; sources = [.learn: .none, .support: .none]; embedded = []
        learnLine = nil; supportLine = nil; time = 0; duration = 0
        loadOffsets(for: item.url)
        let token = UUID()
        loadToken = token

        // Sidecar subtitles first (fast).
        for lang in SubLang.allCases {
            let candidates = item.sidecars.filter { $0.lang == lang }
            // Prefer .ass for English (styled, filterable), .srt otherwise
            // English: prefer an AI translation (<name>.en.ai.srt), then styled .ass; Japanese: .srt.
            let pick = (lang == .support ? candidates.first { $0.url.lastPathComponent.lowercased().hasSuffix(".ai.srt") } : nil)
                ?? candidates.first { $0.url.pathExtension.lowercased() == (lang == .support ? "ass" : "srt") } ?? candidates.first
            if let pick { setSource(.file(pick.url), for: lang) }
        }
        // Embedded tracks, as a fallback.
        let url = item.url
        Task.detached(priority: .userInitiated) {
            let list = EmbeddedSubtitle.list(url)
            let audio = EmbeddedSubtitle.audioLanguages(url)
            await MainActor.run {
                guard self.loadToken == token else { return }
                self.embedded = list
                self.suggestFromTracks(list.map(\.language) + audio)
                for lang in SubLang.allCases where self.sources[lang] == SubtitleSource.none {
                    if let e = list.first(where: { $0.lang == lang }) { self.setSource(.embedded(e.trackNumber), for: lang) }
                }
            }
        }

        // Video
        status = "Preparing \(item.name)…"
        progress = Remuxer.nativeExtensions.contains(url.pathExtension.lowercased()) ? nil : 0
        Task {
            do {
                let playable = try await Remuxer.playableURL(for: url) { p in
                    Task { @MainActor in if self.loadToken == token { self.progress = p } }
                }
                guard self.loadToken == token else { return }
                let asset = AVURLAsset(url: playable)
                let playerItem = AVPlayerItem(asset: asset)
                self.player.replaceCurrentItem(with: playerItem)
                let d = (try? await asset.load(.duration).seconds) ?? 0
                self.duration = d.isFinite ? d : 0
                let saved = self.savedPosition(for: url)
                if saved > 5 && saved < self.duration - 10 {
                    await self.player.seek(to: CMTime(seconds: saved, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    self.tick(saved)
                }
                self.status = nil
                self.progress = nil
                if autoplay { self.player.play() }
                // Warm the cache for the next episode in the background.
                self.prepareNext(after: item)
                self.prepareVocabForNext(after: item)
                if self.autoAlign, self.savedOffsets(for: url) == nil, ProcessInfo.processInfo.environment["DUALSUB_NO_ALIGN"] == nil { self.autoAlignLearning(playable: playable, token: token) }
                if self.autoTranslate, item.hasLearn, !FileManager.default.fileExists(atPath: EpisodeTranslation.outputURL(for: url).path) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if self.loadToken == token, self.translation == nil { self.translateEpisode() }
                    }
                }
            } catch {
                guard self.loadToken == token else { return }
                self.status = nil
                self.progress = nil
                self.errorMessage = "Can't play \(item.name): \(error.localizedDescription)"
            }
        }
    }

    private func prepareNext(after item: VideoItem) {
        guard let i = videos.firstIndex(of: item), videos.indices.contains(i + 1) else { return }
        let next = videos[i + 1].url
        Task.detached(priority: .utility) { _ = try? await Remuxer.playableURL(for: next) { _ in } }
    }

    // MARK: - Subtitles

    func setSource(_ source: SubtitleSource, for lang: SubLang) {
        sources[lang] = source
        switch source {
        case .none:
            tracks[lang] = nil
            refreshLines()
        case .file(let url):
            do { tracks[lang] = try SubtitleParser.load(url: url, lang: lang) }
            catch { errorMessage = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)" }
            refreshLines()
        case .embedded(let n):
            guard let item = current, let e = embedded.first(where: { $0.trackNumber == n }) else { return }
            let token = loadToken
            Task.detached(priority: .userInitiated) {
                let track = try? e.load(from: item.url)
                await MainActor.run {
                    guard self.loadToken == token, self.sources[lang] == source else { return }
                    self.tracks[lang] = track
                    self.refreshLines()
                }
            }
        }
    }

    func loadSubtitlePanel(_ lang: SubLang) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = SubtitleParser.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.directoryURL = current?.url.deletingLastPathComponent() ?? folder
        panel.message = "Choose a \(lang.label) subtitle file"
        if panel.runModal() == .OK, let url = panel.url { loadSubtitle(url: url, lang: lang) }
    }

    func loadSubtitle(url: URL, lang: SubLang?) {
        var l = lang
        if l == nil, let t = try? SubtitleParser.load(url: url, lang: nil) { l = SubtitleParser.guessLanguage(t) }
        setSource(.file(url), for: l ?? .support)
    }

    func availableSources(_ lang: SubLang) -> [(SubtitleSource, String)] {
        var out: [(SubtitleSource, String)] = [(.none, "None")]
        if let current {
            for s in current.sidecars { out.append((.file(s.url), "File: " + s.url.lastPathComponent)) }
        }
        for e in embedded { out.append((.embedded(e.trackNumber), e.label)) }
        if case .file(let u) = sources[lang] ?? .none, !out.contains(where: { $0.0 == .file(u) }) {
            out.append((.file(u), "File: " + u.lastPathComponent))
        }
        return out
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        time = t
        refreshLines()
        if Date().timeIntervalSince(lastSave) > 5 { savePosition(force: false) }
    }

    /// An AI translation uses the Japanese cue timings, so it follows the Japanese offset too.
    var supportEffectiveOffset: Double {
        var ms = supportOffsetMs
        if case .file(let u) = sources[.support] ?? .none, u.lastPathComponent.lowercased().hasSuffix(".ai.srt") { ms += learnOffsetMs }
        return Double(ms) / 1000
    }

    func refreshLines() {
        let learn = tracks[.learn]?.text(at: time - Double(learnOffsetMs) / 1000)
        let support = tracks[.support]?.text(at: time - supportEffectiveOffset)
        if let learn { lastLearnLine = learn }
        if learn != learnLine { learnLine = learn }
        if support != supportLine { supportLine = support }
    }

    /// The track used for A/D/S navigation: Japanese when visible, else English.
    private var navTrack: (SubtitleTrack, Double)? {
        if showLearn, let t = tracks[.learn], !t.cues.isEmpty { return (t, Double(learnOffsetMs) / 1000) }
        if let t = tracks[.support], !t.cues.isEmpty { return (t, supportEffectiveOffset) }
        if let t = tracks[.learn], !t.cues.isEmpty { return (t, Double(learnOffsetMs) / 1000) }
        return nil
    }

    func jumpLine(_ delta: Int) {
        guard let (track, offset) = navTrack else { return }
        let t = time - offset
        let starts = track.cues.map(\.start)
        var target: Double?
        if delta > 0 {
            target = starts.first { $0 > t + 0.05 }
        } else {
            // Previous line: the start of the line before the current one.
            let currentStart = starts.last { $0 <= t + 0.05 }
            if let cs = currentStart, t - cs > 1.0 { target = cs } else {
                target = starts.last { $0 < (currentStart ?? t) - 0.05 }
            }
        }
        if let target { seek(to: target + offset + 0.01) }
    }

    func replayLine() {
        guard let (track, offset) = navTrack else { return }
        let t = time - offset
        if let cue = track.active(at: t).first ?? track.cues.last(where: { $0.start <= t }) {
            seek(to: cue.start + offset + 0.01)
            player.play()
        }
    }

    // MARK: - Transport

    func togglePlay() {
        guard player.currentItem != nil else { return }
        originalClipToken = nil
        if isPlaying { player.pause() } else { closeLookup(); player.play() }
    }

    func seek(by delta: Double) { seek(to: max(0, time + delta)) }

    func seek(to t: Double) {
        let target = min(max(0, t), max(0, duration - 0.1))
        time = target
        refreshLines()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func adjustOffset(_ lang: SubLang, by ms: Int) {
        setOffset(lang, (lang == .learn ? learnOffsetMs : supportOffsetMs) + ms, source: "manual")
        let v = Double(lang == .learn ? learnOffsetMs : supportOffsetMs) / 1000
        flash(String(format: "%@ timing %@%.1f s", lang.label, v > 0 ? "+" : (v < 0 ? "−" : "±"), abs(v)))
    }

    func setOffset(_ lang: SubLang, _ ms: Int, source: String) {
        if lang == .learn { learnOffsetMs = ms } else { supportOffsetMs = ms }
        if source == "manual" { offsetNote = nil }
        refreshLines()
        guard let current else { return }
        var all = UserDefaults.standard.dictionary(forKey: "offsets") ?? [:]
        all[current.url.path] = ["ja": learnOffsetMs, "en": supportOffsetMs, "source": source, "note": offsetNote ?? ""]
        UserDefaults.standard.set(all, forKey: "offsets")
    }

    func savedOffsets(for url: URL) -> [String: Any]? {
        UserDefaults.standard.dictionary(forKey: "offsets")?[url.path] as? [String: Any]
    }

    private func loadOffsets(for url: URL) {
        let saved = savedOffsets(for: url)
        learnOffsetMs = saved?["ja"] as? Int ?? 0
        supportOffsetMs = saved?["en"] as? Int ?? 0
        let note = saved?["note"] as? String ?? ""
        offsetNote = note.isEmpty ? nil : note
    }

    /// Re-run detection for the current video (from the settings popover).
    func redetectOffset() {
        guard let current else { return }
        let token = loadToken
        Task {
            guard let playable = try? await Remuxer.playableURL(for: current.url, progress: { _ in }) else { return }
            self.autoAlignLearning(playable: playable, token: token, force: true)
        }
    }

    /// Estimates how far the Japanese subtitles are off, using the speech in the audio and,
    /// when available, the English subtitles. Applies it only when the evidence agrees.
    func autoAlignLearning(playable: URL, token: UUID, force: Bool = false) {
        guard let learn = tracks[.learn]?.cues, !learn.isEmpty else {
            // Japanese may still be loading (embedded); try again shortly.
            if !force { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.loadToken == token, self.tracks[.learn] != nil else { return }
                self.autoAlignLearning(playable: playable, token: token, force: true)
            } }
            return
        }
        let support = tracks[.support]?.cues
        isAligning = true
        Task.detached(priority: .utility) {
            let env = (try? await Aligner.envelope(of: playable)) ?? []
            let decision = Aligner.decideLearningOffset(learn: learn, support: support, envelope: env)
            await MainActor.run {
                self.isAligning = false
                guard self.loadToken == token else { return }
                NSLog("DualSub align: \(decision.log)")
                if let ms = decision.offsetMs {
                    self.offsetNote = decision.note
                    self.setOffset(.learn, ms, source: "auto")
                    if ms != 0 { self.flash(decision.note) }
                } else {
                    self.offsetNote = decision.note
                    self.setOffset(.learn, self.learnOffsetMs, source: "auto")
                    if force { self.flash(decision.note) }
                }
            }
        }
    }

    func toggleFullScreen() { NSApp.keyWindow?.toggleFullScreen(nil) }

    // MARK: - Positions

    private func savedPosition(for url: URL) -> Double {
        (UserDefaults.standard.dictionary(forKey: "positions")?[url.path] as? Double) ?? 0
    }

    func savePosition(force: Bool, value: Double? = nil) {
        guard let current, player.currentItem != nil || value != nil else { return }
        lastSave = Date()
        var dict = UserDefaults.standard.dictionary(forKey: "positions") ?? [:]
        dict[current.url.path] = value ?? time
        UserDefaults.standard.set(dict, forKey: "positions")
    }

    // MARK: - Lookup

    func hoverSubtitles(_ inside: Bool) {
        guard pauseOnHover else { return }
        if inside, isPlaying { player.pause(); pausedByHover = true }
        else if !inside, pausedByHover, selection == nil { player.play(); pausedByHover = false }
    }

    func select(line: String, lineIndex: Int, start: Int, length: Int, extend: Bool = false) {
        if isPlaying { player.pause() }
        pausedByHover = false
        var sel = Selection(line: line, lineIndex: lineIndex, start: start, length: length)
        if extend, let old = selection, old.line == line, old.lineIndex == lineIndex {
            let lo = min(old.start, start), hi = max(old.start + old.length, start + length)
            sel.start = lo; sel.length = hi - lo
            let text = String(Array(line)[lo..<hi])
            selection = sel
            lookup(phrase: text)
            return
        }
        // Single click: longest dictionary match starting at the word (within its row).
        let chars = Array(line)
        let rowEnd = chars[start...].firstIndex(of: "\n") ?? chars.count
        let rest = String(chars[start..<rowEnd])
        let (len, res) = Languages.pack.dictionary?.scan(rest) ?? (0, [])
        if len > 0 { sel.length = len }
        selection = sel
        lookupQuery = String(chars[start..<min(chars.count, start + sel.length)])
        results = res
    }

    /// Drag selection: highlight characters without looking up yet.
    func selectRange(line: String, lineIndex: Int, start: Int, length: Int) {
        if isPlaying { player.pause() }
        pausedByHover = false
        selection = Selection(line: line, lineIndex: lineIndex, start: start, length: length)
    }

    func lookup(phrase: String) {
        let phrase = phrase.components(separatedBy: .whitespacesAndNewlines).joined()
        lookupQuery = phrase
        guard let dict = Languages.pack.dictionary else { results = []; return }
        let exact = dict.lookupExact(phrase)
        if !exact.isEmpty { results = exact; return }
        results = dict.scan(phrase).1
    }

    var lookupOpen: Bool { selection != nil || !results.isEmpty || !lookupQuery.isEmpty }

    func closeLookup() {
        selection = nil
        results = []
        lookupQuery = ""
    }

    var selectedText: String {
        guard let s = selection else { return lookupQuery }
        let chars = Array(s.line)
        return String(chars[max(0, s.start)..<min(chars.count, s.start + s.length)]).replacingOccurrences(of: "\n", with: "")
    }

    /// ⇧← / ⇧→: grow or shrink the selection one character at its end (or start, for ⇧← on one char).
    func extendSelection(by delta: Int) {
        guard var s = selection else { return }
        let chars = Array(s.line)
        func step() {
            if delta > 0 { s.length = min(chars.count - s.start, s.length + 1) }
            else if s.length > 1 { s.length -= 1 }
            else if s.start > 0 { s.start -= 1; s.length += 1 }
        }
        step()
        if chars[s.start + s.length - 1] == "\n" || chars[s.start] == "\n" { step() }   // hop over the row break
        selection = s
        lookup(phrase: selectedText)
    }

    func copyCurrentLine() {
        let text = [learnLine, supportLine].compactMap { $0 }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash("Copied line")
    }

    /// Opens the learning language's online dictionary (jisho.org for Japanese, Wiktionary otherwise) on `text`.
    func openWebDictionary(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let esc = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))),
              let url = URL(string: Languages.pack.webDictionary.url + esc) else { return }
        NSWorkspace.shared.open(url)
    }

    @Published var toast: String?
    func flash(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if self?.toast == s { self?.toast = nil } }
    }
}
