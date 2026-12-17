import AppKit
import SwiftUI

@main
struct DualSubPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = PlayerModel.shared

    init() {
        Languages.migrate()
        if CommandLineTool.runIfRequested() { exit(0) }
    }

    var body: some Scene {
        Window("DualSub Player", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 800, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 800)

        Settings {
            SettingsView().environmentObject(model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { model.openFolderPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts  (?)") { model.showShortcuts = true }
            }
            CommandMenu("Playback") {
                Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                Button("Back 5 Seconds") { model.seek(by: -5) }
                Button("Forward 5 Seconds") { model.seek(by: 5) }
                Divider()
                Button("Previous Line  (A)") { model.jumpLine(-1) }
                Button("Next Line  (D)") { model.jumpLine(1) }
                Button("Replay Line  (S)") { model.replayLine() }
                Divider()
                Button("Previous Video") { model.playAdjacent(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command])
                Button("Next Video") { model.playAdjacent(1) }.keyboardShortcut(.rightArrow, modifiers: [.command])
            }
            CommandMenu("Subtitles") {
                Toggle("Show Japanese  (J)", isOn: Binding(get: { model.showJA }, set: { model.showJA = $0 }))
                Toggle("Show English  (E)", isOn: Binding(get: { model.showEN }, set: { model.showEN = $0 }))
                Toggle("Furigana", isOn: $model.showFurigana)
                Divider()
                Button("Load Japanese Subtitle…") { model.loadSubtitlePanel(.ja) }
                Button("Load English Subtitle…") { model.loadSubtitlePanel(.en) }
                Divider()
                Button("Japanese Earlier −100 ms  ( [ )") { model.adjustOffset(.ja, by: -100) }
                Button("Japanese Later +100 ms  ( ] )") { model.adjustOffset(.ja, by: 100) }
                Button("English Earlier −100 ms  ( ⇧[ )") { model.adjustOffset(.en, by: -100) }
                Button("English Later +100 ms  ( ⇧] )") { model.adjustOffset(.en, by: 100) }
                Button("Re-detect Japanese Timing") { model.redetectOffset() }
                Divider()
                Button("Explain Current Line  (G)") { model.explainCurrentLine() }
                Button("Episode Prep: Vocab & Grammar  (V)") { model.toggleVocab() }
                Button(model.translation == nil ? "Translate Episode with AI" : "Cancel AI Translation") {
                    model.translation == nil ? model.translateEpisode() : model.cancelTranslation()
                }
                Divider()
                Button("Copy Current Line") { model.copyCurrentLine() }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: Any?
    private var clickMonitor: Any?
    private var tipTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global(qos: .utility).async { ClaudeCodeCLI.shared.warmUp() }
        MainActor.assumeIsolated { if Speech.naturalVoice { Voicevox.shared.prepare() } }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { KeyHandler.handle(event) }
            return handled ? nil : event
        }
        // A click anywhere outside the lookup card (and outside the Japanese line, where it picks another word) closes it.
        // SwiftUI rebuilds toolbar items as state changes, so re-apply their tooltips now and then (cheap).
        tipTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { ToolbarTips.apply() } }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated { OutsideClick.handle(event) }
            return event
        }
        // Test hook: DUALSUB_OPEN=<folder or video> opens it at launch.
        if let path = ProcessInfo.processInfo.environment["DUALSUB_OPEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { PlayerModel.shared.open(url: URL(fileURLWithPath: path)) }
            }
        }
        // Test hook: DUALSUB_SELFTEST=<out.png> plays, seeks into dialogue, clicks the
        // first Japanese word via the same code path as a click, and snapshots the window.
        if let out = ProcessInfo.processInfo.environment["DUALSUB_SELFTEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                MainActor.assumeIsolated { SelfTest.run(out: out) }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { MainActor.assumeIsolated { PlayerModel.shared.open(url: url) } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Where the lookup card and the Japanese subtitle line are, in SwiftUI global (top-left) coordinates.
@MainActor
enum OutsideClick {
    static var cardFrame: CGRect?
    static var lineFrame: CGRect?

    /// Closes the lookup card for a click outside it in the player window. Returns true if it closed it.
    @discardableResult
    static func handle(_ event: NSEvent) -> Bool {
        let m = PlayerModel.shared
        guard m.lookupOpen, let w = event.window, let content = w.contentView,
              !(w is NSPanel), !w.className.contains("Popover") else { return false }
        let p = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
        if cardFrame?.contains(p) == true || lineFrame?.contains(p) == true { return false }
        m.closeLookup()
        if let fr = w.firstResponder as? NSTextView, fr.isFieldEditor { w.makeFirstResponder(nil) }
        return true
    }
}

@MainActor
enum KeyHandler {
    static func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let inText: Bool = {
            guard let r = event.window?.firstResponder as? NSTextView else { return false }
            return r.isEditable || r.selectedRange().length > 0
        }()
        // ⌘C copies the subtitle selection / current line unless a text field or selected text has focus.
        if flags == [.command], event.charactersIgnoringModifiers == "c", !inText {
            return PlayerModel.shared.copyForCommandC()
        }
        if !flags.isEmpty { return false }
        let m = PlayerModel.shared
        // Esc closes the lookup card (even while its search box is focused), else the Vocab or Explain panel.
        if event.keyCode == 53 {
            if m.showShortcuts { m.showShortcuts = false; return true }
            if m.lookupOpen { m.closeLookup(); event.window?.makeFirstResponder(nil); return true }
            if m.vocabState != nil { m.closeVocab(); return true }
            if m.explainState != nil { m.closeExplain(); return true }
            return false
        }
        // Let text fields (lookup box, popover fields) receive typing.
        if let tv = event.window?.firstResponder as? NSTextView, tv.isEditable { return false }
        if event.characters == "?" { m.showShortcuts.toggle(); return true }
        switch event.keyCode {
        case 49: m.togglePlay(); return true            // space
        case 123, 124:                                   // ← / →
            // ⇧←/→ extends a subtitle selection when one exists; otherwise arrows always seek ∓5 s.
            // (Not `case 123, 124 where …`: a Swift `where` binds only to the last pattern, so 123
            // matched unconditionally and plain ← never seeked.)
            let dir = event.keyCode == 123 ? -1 : 1
            if event.modifierFlags.contains(.shift), m.selection != nil { m.extendSelection(by: dir) }
            else { m.seek(by: Double(5 * dir)) }
            return true
        default: break
        }
        let chars = event.characters ?? ""
        if ["{", "}"].contains(chars) || (event.modifierFlags.contains(.shift) && ["[", "]"].contains(event.charactersIgnoringModifiers ?? "")) {
            let c = chars == "{" || event.charactersIgnoringModifiers == "[" ? "{" : "}"
            m.adjustOffset(.en, by: c == "{" ? -100 : 100); return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": m.jumpLine(-1)
        case "d": m.jumpLine(1)
        case "s": m.replayLine()
        case "j": m.showJA.toggle(); m.flash(m.showJA ? "Japanese on" : "Japanese off")
        case "e": m.showEN.toggle(); m.flash(m.showEN ? "English on" : "English off")
        case "f": m.toggleFullScreen()
        case "g": m.explainState == nil ? m.explainCurrentLine() : m.closeExplain()
        case "v": m.toggleVocab()
        case "p": m.speakCurrent()
        case "[": m.adjustOffset(.ja, by: -100)
        case "]": m.adjustOffset(.ja, by: 100)
        case "{": m.adjustOffset(.en, by: -100)
        case "}": m.adjustOffset(.en, by: 100)
        default: return false
        }
        return true
    }
}

/// Command-line helpers for testing without the UI:
///   DualSubPlayer --remux in.mkv out.mp4
///   DualSubPlayer --lookup 食べられなかった
///   DualSubPlayer --subs file.ass
enum CommandLineTool {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard args.count >= 3 else { return false }
        switch args[1] {
        case "--remux":
            let sem = DispatchSemaphore(value: 0)
            let start = Date()
            Task.detached {
                do {
                    try await Remuxer.remuxNative(src: URL(fileURLWithPath: args[2]), dst: URL(fileURLWithPath: args[3])) { _ in }
                    print("ok in \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
                } catch { print("error: \(error)") }
                sem.signal()
            }
            sem.wait()
            return true
        case "--lookup":
            for word in args.dropFirst(2) {
                let (len, res) = Languages.pack.dictionary?.scan(word) ?? (0, [])
                print("\(word): matched \(len) chars")
                for r in res.prefix(4) {
                    print("  \(r.headword) [\(r.reading ?? "")] \(r.reasons) — \(r.entry.senses.first?.g.prefix(3).joined(separator: "; ") ?? "")")
                }
            }
            return true
        case "--tokens":
            for line in args.dropFirst(2) { print(Languages.pack.tokenize(line).map(\.text).joined(separator: " | ")) }
            return true
        case "--subs":
            let url = URL(fileURLWithPath: args[2])
            if let t = try? SubtitleParser.load(url: url, lang: nil) {
                print("\(t.cues.count) cues, guessed \(SubtitleParser.guessLanguage(t))")
                for c in t.cues.prefix(Int(args.count > 3 ? args[3] : "12") ?? 12) { print(String(format: "%8.2f %8.2f ", c.start, c.end) + c.text.replacingOccurrences(of: "\n", with: " / ")) }
            }
            return true
        case "--align":
            // --align video.mkv [video2.mkv …]: measure JA/EN offsets against audio and each other.
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                for path in args.dropFirst(2) {
                    let url = URL(fileURLWithPath: path)
                    let listing = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
                    let side = SubtitleParser.sidecars(for: url, in: listing)
                    func track(_ l: SubLang) -> SubtitleTrack? {
                        let c = side.filter { $0.lang == l }
                        let pick = c.first { $0.url.pathExtension == (l == .en ? "ass" : "srt") } ?? c.first
                        return pick.flatMap { try? SubtitleParser.load(url: $0.url, lang: l) }
                    }
                    let ja = track(.ja), en = track(.en)
                    var line = url.lastPathComponent.prefix(36) + ": "
                    do {
                        // Use the cached MP4 if there is one; otherwise remux to a temp file and delete it.
                        var playable = Remuxer.cacheURL(for: url)
                        var temp: URL?
                        if !FileManager.default.fileExists(atPath: playable.path) {
                            temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
                            try await Remuxer.remuxNative(src: url, dst: temp!) { _ in }
                            playable = temp!
                        }
                        defer { if let temp { try? FileManager.default.removeItem(at: temp) } }
                        let env = try await Aligner.envelope(of: playable)
                        if let ja, let e = Aligner.alignToAudio(ja.cues, envelope: env) { line += "JA→audio \(e)  " }
                        if let en, let e = Aligner.alignToAudio(en.cues, envelope: env) { line += "EN→audio \(e)  " }
                        if let ja { line += "\n    DECISION: \(Aligner.decideJapaneseOffset(ja: ja.cues, en: en?.cues, envelope: env).note)\n    " }
                    } catch { line += "audio error \(error)  " }
                    if let ja, let en, let e = Aligner.alignToTrack(ja.cues, reference: en.cues) { line += "JA→EN \(e)" }
                    print(line)
                }
                sem.signal()
            }
            sem.wait()
            return true
        case "--translate", "--explain":
            // --translate video.mkv  |  --explain "日本語の行"  (uses the configured AI backend)
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                do {
                    if args[1] == "--translate" {
                        let url = URL(fileURLWithPath: args[2])
                        let jaURL = url.deletingPathExtension().appendingPathExtension("ja.srt")
                        let ja = try SubtitleParser.load(url: jaURL, lang: .ja)
                        let start = Date()
                        let out = try await EpisodeTranslation.run(video: url, ja: ja.cues) { done, u in
                            print("progress \(done)/\(ja.cues.count) \(u.summary)")
                        }
                        print("wrote \(out.path) in \(Int(Date().timeIntervalSince(start)))s")
                    } else {
                        let printed = DataBox()
                        let (text, usage, timing) = try await AI.streamText(instructions: Prompts.explainInstructions,
                                                                            user: "LINE TO EXPLAIN: \(args[2])", model: AI.explainModel) { t in
                            let done = printed.string.count
                            if t.count > done { FileHandle.standardOutput.write(Data(String(t.dropFirst(done)).utf8)); printed.append(Data(String(t.dropFirst(done)).utf8)) }
                        }
                        if printed.string.isEmpty { print(text) }
                        print("\n\(AI.explainModel) · \(timing.summary) · \(usage.summary)")
                    }
                } catch { print("error: \(error.localizedDescription)") }
                sem.signal()
            }
            sem.wait()
            return true
        case "--coverage":
            // --coverage video.mkv: the All words and every-pattern lists (local, no AI), with timing.
            let url = URL(fileURLWithPath: args[2])
            let (ja, en) = EpisodeVocab.loadSubtitles(for: url)
            let t0 = Date()
            let words = EpisodeCoverage.words(ja: ja, en: en)
            let t1 = Date()
            let pats = Languages.pack.grammarPatterns(ja, support: en)
            print(String(format: "%d Japanese lines · %d words (%.2f s) · %d patterns (%.2f s) · level %@", ja.count, words.count,
                         t1.timeIntervalSince(t0), pats.count, Date().timeIntervalSince(t1), Languages.learnerLevel.id))
            let byLevel = Dictionary(grouping: words, by: { Languages.pack.levelLabel($0.level) ?? "not on level lists" }).mapValues(\.count)
            print("Levels: " + byLevel.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") +
                  " · hidden as easy at this level: \(words.filter { Languages.learnerLevel.isEasy($0.level) }.count)")
            for w in words.prefix(Int(args.count > 3 ? args[3] : "25") ?? 25) {
                print("  \(EpisodeVocab.timestamp(w.first.start))  \(w.word) \(w.reading ?? "")  \(Languages.pack.levelLabel(w.level) ?? "-")  ×\(w.count)  \(w.gloss)")
            }
            print("patterns:")
            for p in pats { print("  ×\(p.count)  \(p.label)  — \(p.examples.first.map { "\($0.ja) [\($0.hit ?? "")]" } ?? "")") }
            exit(0)
        case "--vocab":
            // --vocab video.mkv [--fresh]: build (or show the saved) episode vocab + grammar and print it.
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let url = URL(fileURLWithPath: args[2])
                let (ja, en) = EpisodeVocab.loadSubtitles(for: url)
                var cached = args.contains("--fresh") ? nil : EpisodeVocab.cached(url)
                if let c = cached, c.grammar != nil { print("(saved)\n" + EpisodeVocab.markdown(c)); sem.signal(); return }
                print("subtitles: \(ja.count) Japanese, \(en?.count ?? 0) English cues")
                print("grammar pre-scan: " + Languages.pack.grammarPreScan(ja).prefix(15).map { "\($0.label.components(separatedBy: " ").first!)×\($0.count)" }.joined(separator: " "))
                do {
                    let t0 = Date()
                    async let g = EpisodeGrammar.run(video: url, ja: ja, en: en, known: EpisodeGrammar.knownGrammar())
                    if cached == nil { cached = try await EpisodeVocab.run(video: url, ja: ja, en: en, known: EpisodeVocab.knownWords()) { print($0) } }
                    let gr = try await g
                    var r = cached!
                    r.grammar = gr.points; r.grammarSeconds = gr.seconds; r.grammarUsage = gr.usage
                    EpisodeVocab.save(r, for: url)
                    print(EpisodeVocab.markdown(r))
                    print(String(format: "vocab %.1fs (%@) · grammar %.1fs (%@) · wall %.1fs", r.seconds, r.usage, gr.seconds, gr.usage, Date().timeIntervalSince(t0)))
                } catch { print("error: \(error.localizedDescription)") }
                sem.signal()
            }
            sem.wait()
            return true
        case "--baseline":
            // --baseline video: deterministic dump of everything local (subtitles, tokens, lookups, readings, levels,
            // candidates, patterns) to compare behaviour before and after a refactor.
            let url = URL(fileURLWithPath: args[2])
            let (ja, en) = EpisodeVocab.loadSubtitles(for: url)
            print("cues \(ja.count) / \(en?.count ?? -1)")
            for c in ja { print("L \(c.start) \(c.text.replacingOccurrences(of: "\n", with: " / "))") }
            for c in (en ?? []).prefix(400) { print("S \(c.start) \(c.text.replacingOccurrences(of: "\n", with: " / "))") }
            for c in ja.prefix(120) {
                let line = EpisodeVocab.clean(c.text)
                let toks = Languages.pack.tokenize(line)
                print("T " + toks.map { $0.text + ($0.isWord ? "" : "~") }.joined(separator: "|"))
                if let t = toks.first(where: \.isWord) {
                    let chars = Array(line)
                    let (len, res) = Languages.pack.dictionary?.scan(String(chars[t.offset...])) ?? (0, [])
                    print("K \(len) " + res.prefix(3).map { "\($0.headword)[\($0.reading ?? "")]\($0.reasons)\(Languages.pack.level($0.headword, reading: $0.reading) ?? 0)" }.joined(separator: " "))
                }
                print("R \(Languages.pack.reading(of: line) ?? "-")")
            }
            for w in EpisodeCoverage.words(ja: ja, en: en) { print("W \(w.word) \(w.reading ?? "") \(w.level ?? 0) \(w.count) \(w.gloss)") }
            for p in Languages.pack.grammarPatterns(ja, support: en) { print("P \(p.label) \(p.count) \(p.examples.map { $0.hit ?? "" })") }
            for c in Languages.pack.vocabCandidates(ja, known: EpisodeVocab.knownWords(), limit: 150, includeBasic: Languages.learnerLevel.includesBasics, hideEasy: true) { print("C \(c.headword) \(c.count) \(c.level ?? 0) \(c.cues.prefix(5))") }
            for c in Languages.pack.vocabCandidates(ja, known: [], limit: 150, includeBasic: true, hideEasy: true) { print("B \(c.headword) \(c.count)") }
            for g in Languages.pack.grammarPreScan(ja) { print("G \(g.label) \(g.count)") }
            exit(0)
        case "--embedded":
            let url = URL(fileURLWithPath: args[2])
            for e in EmbeddedSubtitle.list(url) {
                let t = try? e.load(from: url)
                print(e.label, e.codec, t?.cues.count ?? -1)
                for c in (t?.cues ?? []).prefix(5) { print("   ", c.start, c.text) }
            }
            return true
        default:
            return false
        }
    }
}
