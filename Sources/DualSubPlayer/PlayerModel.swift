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
    var hasJA: Bool { sidecars.contains { $0.lang == .ja } }
    var hasEN: Bool { sidecars.contains { $0.lang == .en } }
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
    @Published var sources: [SubLang: SubtitleSource] = [.ja: .none, .en: .none]
    @Published var embedded: [EmbeddedSubtitle] = []
    @Published var jaLine: String?
    @Published var enLine: String?

    // Lookup
    @Published var selection: Selection?
    @Published var lookupQuery: String = ""
    @Published var results: [LookupResult] = []
    @Published var showFurigana = false

    // Settings (persisted)
    @AppStorage("showJA") var showJA = true { willSet { objectWillChange.send() } }
    @AppStorage("showEN") var showEN = true { willSet { objectWillChange.send() } }
    @AppStorage("jaOffsetMs") var jaOffsetMs = 0 { willSet { objectWillChange.send() } }
    @AppStorage("enOffsetMs") var enOffsetMs = 0 { willSet { objectWillChange.send() } }
    @AppStorage("jaFontSize") var jaFontSize = 30.0 { willSet { objectWillChange.send() } }
    @AppStorage("enFontSize") var enFontSize = 20.0 { willSet { objectWillChange.send() } }
    @AppStorage("pauseOnHover") var pauseOnHover = true { willSet { objectWillChange.send() } }
    @AppStorage("lookupOnHover") var lookupOnHover = false { willSet { objectWillChange.send() } }
    @AppStorage("autoplayNext") var autoplayNext = true { willSet { objectWillChange.send() } }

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
            self?.isPlaying = s != .paused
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
        self.folder = folder
        self.videos = vids.map { VideoItem(url: $0, sidecars: SubtitleParser.sidecars(for: $0, in: listing)) }
        UserDefaults.standard.set(folder.path, forKey: "lastFolder")
        if let select, let item = videos.first(where: { $0.url.standardizedFileURL == select.standardizedFileURL }) {
            play(item, autoplay: autoplay)
        } else if videos.isEmpty {
            errorMessage = "No videos found in \(folder.lastPathComponent)"
        }
    }

    func playAdjacent(_ delta: Int) {
        guard let current, let i = videos.firstIndex(of: current) else { return }
        let j = i + delta
        if videos.indices.contains(j) { play(videos[j], autoplay: true) }
    }

    func play(_ item: VideoItem, autoplay: Bool = true) {
        savePosition(force: true)
        current = item
        UserDefaults.standard.set(item.url.path, forKey: "lastVideo")
        errorMessage = nil
        closeLookup()
        player.replaceCurrentItem(with: nil)
        tracks = [:]; sources = [.ja: .none, .en: .none]; embedded = []
        jaLine = nil; enLine = nil; time = 0; duration = 0
        let token = UUID()
        loadToken = token

        // Sidecar subtitles first (fast).
        for lang in SubLang.allCases {
            let candidates = item.sidecars.filter { $0.lang == lang }
            // Prefer .ass for English (styled, filterable), .srt otherwise
            let pick = candidates.first { $0.url.pathExtension.lowercased() == (lang == .en ? "ass" : "srt") } ?? candidates.first
            if let pick { setSource(.file(pick.url), for: lang) }
        }
        // Embedded tracks, as a fallback.
        let url = item.url
        Task.detached(priority: .userInitiated) {
            let list = EmbeddedSubtitle.list(url)
            await MainActor.run {
                guard self.loadToken == token else { return }
                self.embedded = list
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
        setSource(.file(url), for: l ?? .en)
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

    func refreshLines() {
        let ja = tracks[.ja]?.text(at: time - Double(jaOffsetMs) / 1000)
        let en = tracks[.en]?.text(at: time - Double(enOffsetMs) / 1000)
        if ja != jaLine { jaLine = ja }
        if en != enLine { enLine = en }
    }

    /// The track used for A/D/S navigation: Japanese when visible, else English.
    private var navTrack: (SubtitleTrack, Double)? {
        if showJA, let t = tracks[.ja], !t.cues.isEmpty { return (t, Double(jaOffsetMs) / 1000) }
        if let t = tracks[.en], !t.cues.isEmpty { return (t, Double(enOffsetMs) / 1000) }
        if let t = tracks[.ja], !t.cues.isEmpty { return (t, Double(jaOffsetMs) / 1000) }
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
        if lang == .ja { jaOffsetMs += ms } else { enOffsetMs += ms }
        refreshLines()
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
        // Single click: longest dictionary match starting at the word.
        let chars = Array(line)
        let rest = String(chars[start...])
        let (len, res) = JMDict.shared.scan(rest)
        if len > 0 { sel.length = len }
        selection = sel
        lookupQuery = String(chars[start..<min(chars.count, start + sel.length)])
        results = res
    }

    func lookup(phrase: String) {
        lookupQuery = phrase
        let exact = JMDict.shared.lookupExact(phrase)
        if !exact.isEmpty { results = exact; return }
        results = JMDict.shared.scan(phrase).1
    }

    func closeLookup() {
        selection = nil
        results = []
        lookupQuery = ""
    }

    var selectedText: String {
        guard let s = selection else { return lookupQuery }
        let chars = Array(s.line)
        return String(chars[s.start..<min(chars.count, s.start + s.length)])
    }

    func copyCurrentLine() {
        let text = [jaLine, enLine].compactMap { $0 }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash("Copied line")
    }

    func openJisho(_ text: String) {
        var c = URLComponents(string: "https://jisho.org/search/")!
        c.path += text
        if let url = c.url { NSWorkspace.shared.open(url) }
    }

    @Published var toast: String?
    func flash(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if self?.toast == s { self?.toast = nil } }
    }
}
