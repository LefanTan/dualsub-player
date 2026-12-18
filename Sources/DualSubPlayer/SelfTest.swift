import AppKit
import SwiftUI
import AVFoundation

/// Automated smoke test used during development (see DUALSUB_SELFTEST in App.swift).
@MainActor
enum SelfTest {
    static func log(_ s: String) {
        let path = ProcessInfo.processInfo.environment["DUALSUB_SELFTEST"]! + ".log"
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
        else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    /// DUALSUB_SCREENSHOTS=<dir>: README screenshots (main, lookup, explain, vocab, grammar) with real AI answers.
    static func screenshots(_ dir: String) {
        let m = PlayerModel.shared
        func shot(_ name: String) { snapshot(dir + "/" + name + ".png") }
        func wait(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        func poll(_ done: @escaping () -> Bool, _ then: @escaping () -> Void, t0: Date = Date()) {
            if done() || Date().timeIntervalSince(t0) > 120 { wait(0.8, then); return }
            wait(0.5) { poll(done, then, t0: t0) }
        }
        m.player.pause()
        m.seek(to: 10.5)
        wait(1.5) {
            m.player.pause()
            shot("main")
            if let learn = m.learnLine, let r = learn.range(of: "京都") {
                m.select(line: learn, lineIndex: 0, start: learn.distance(from: learn.startIndex, to: r.lowerBound), length: 2)
            }
            wait(1.0) {
                shot("lookup")
                m.closeLookup()
                m.seek(to: 15)
                wait(0.8) {
                    m.explainCurrentLine()
                    poll({ m.explainState?.loading == false }) {
                        shot("explain")
                        m.closeExplain()
                        m.seek(to: 10.5)
                        m.openVocab()
                        poll({ m.vocabState?.loading == false && m.vocabState?.grammarLoading == false }) {
                            shot("vocab")
                            m.vocabState?.tab = .grammar
                            wait(0.8) { shot("grammar"); log("done") }
                        }
                    }
                }
            }
        }
    }

    /// DUALSUB_DEMO=<dir>: frames for the site's demo GIF. Plays from DUALSUB_DEMO_T for a few seconds, looks up
    /// DUALSUB_DEMO_WORD, then opens Explain on the line. Writes f0000.png… and concat.txt (ffmpeg concat list).
    static func demo(_ dir: String) {
        let m = PlayerModel.shared
        let env = ProcessInfo.processInfo.environment
        let t0 = Double(env["DUALSUB_DEMO_T"] ?? "0") ?? 0
        let word = env["DUALSUB_DEMO_WORD"] ?? ""
        let play = Double(env["DUALSUB_DEMO_PLAY"] ?? "2.5") ?? 2.5
        var n = 0, list = ""
        func frame(_ dur: Double) {
            let name = String(format: "f%04d.png", n); n += 1
            snapshot(dir + "/" + name)
            list += "file '\(name)'\nduration \(dur)\n"
        }
        func wait(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        func every(_ step: Double, _ times: Int, _ then: @escaping () -> Void) {
            if times == 0 { then(); return }
            frame(step); wait(step) { every(step, times - 1, then) }
        }
        @MainActor func ready(_ k: Int, _ go: @escaping () -> Void) {   // wait for embedded English to be extracted
            if m.tracks[.support] != nil || k > 60 { go() } else { wait(0.5) { ready(k + 1, go) } }
        }
        ready(0) {
        m.seek(to: t0)
        m.player.play()
        wait(1.0) {
            every(0.2, Int(play / 0.2)) {
                m.player.pause()
                if let learn = m.learnLine, let r = learn.range(of: word) {
                    m.select(line: learn, lineIndex: 0, start: learn.distance(from: learn.startIndex, to: r.lowerBound), length: word.count)
                }
                wait(0.8) {
                    frame(2.2)
                    m.closeLookup()
                    m.explainCurrentLine()
                    @MainActor func stream(_ k: Int) {
                        if m.explainState?.loading == false || k > 90 {
                            wait(0.5) {
                                frame(3.0)
                                try? list.write(toFile: dir + "/concat.txt", atomically: true, encoding: .utf8)
                                log("demo frames: \(n), ja=\(m.learnLine ?? "-") en=\(m.supportLine ?? "-")"); log("done")
                            }
                            return
                        }
                        frame(0.25); wait(0.5) { stream(k + 1) }
                    }
                    stream(0)
                }
            }
        }
        }
    }

    /// DUALSUB_DEMO_LONG=1: a ~25 s scripted session for a screen recording (no snapshots): plays from
    /// DUALSUB_DEMO_T, looks up DUALSUB_DEMO_WORD, opens Explain, then Episode Prep (key words, then grammar).
    /// Logs "window <frame>" first (for the recorder) and "go" when playback starts.
    static func demoLong() {
        let m = PlayerModel.shared
        let env = ProcessInfo.processInfo.environment
        let t0 = Double(env["DUALSUB_DEMO_T"] ?? "0") ?? 0
        let word = env["DUALSUB_DEMO_WORD"] ?? ""
        func wait(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        @MainActor func ready(_ k: Int, _ go: @escaping () -> Void) {
            if m.tracks[.support] != nil || k > 60 { go() } else { wait(0.5) { ready(k + 1, go) } }
        }
        // Frames: the window at nominal resolution every 0.1 s, JPEG-encoded off the main thread, with a concat
        // list of real durations (DUALSUB_DEMO_LONG_DIR).
        let dir = env["DUALSUB_DEMO_LONG_DIR"] ?? NSTemporaryDirectory()
        let q = DispatchQueue(label: "frames")
        var recording = false, n = 0, last = Date(), list = ""
        let wid = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }).map { CGWindowID($0.windowNumber) }
        func grab() {
            guard recording, let wid else { return }
            let now = Date()
            if n > 0 { let d = now.timeIntervalSince(last); q.async { list += "duration \(d)\n" } }
            last = now
            if let img = CGWindowListCreateImage(.null, .optionIncludingWindow, wid, [.boundsIgnoreFraming, .nominalResolution]) {
                let name = String(format: "r%05d.jpg", n); n += 1
                q.async {
                    list += "file '\(name)'\n"
                    let data = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                    try? data?.write(to: URL(fileURLWithPath: dir + "/" + name))
                }
            }
            wait(0.08) { grab() }
        }
        func stopRecording(_ then: @escaping () -> Void) {
            recording = false
            q.async {
                list += "duration 0.1\n"
                try? list.write(toFile: dir + "/concat.txt", atomically: true, encoding: .utf8)
                DispatchQueue.main.async { then() }
            }
        }
        // Build Episode Prep first (real AI unless saved) so the recording shows the finished lists.
        @MainActor func prepped(_ k: Int, _ go: @escaping () -> Void) {
            let st = m.vocabState
            if (st?.loading == false && st?.grammarLoading == false) || k > 360 { log("prep ready after \(k / 2) s"); m.closeVocab(); go() }
            else { wait(0.5) { prepped(k + 1, go) } }
        }
        ready(0) {
          m.openVocab()
          prepped(0) {
            m.player.pause()
            m.seek(to: t0)
            wait(4.0) {
                log("go")
                recording = true; grab()
                m.player.play()
                wait(7.0) {
                    m.player.pause()
                    if let learn = m.learnLine, let r = learn.range(of: word) {
                        m.select(line: learn, lineIndex: 0, start: learn.distance(from: learn.startIndex, to: r.lowerBound), length: word.count)
                    }
                    wait(3.5) {
                        m.closeLookup()
                        m.explainCurrentLine()
                        wait(5.0) {
                            m.closeExplain()
                            m.openVocab()
                            wait(4.5) {
                                m.vocabState?.tab = .grammar
                                wait(3.5) { m.closeVocab(); wait(1.0) { stopRecording { log("frames \(n)"); log("done") } } }
                            }
                        }
                    }
                }
            }
          }
        }
    }

    static func run(out: String) {
        let m = PlayerModel.shared
        if let dir = ProcessInfo.processInfo.environment["DUALSUB_SCREENSHOTS"] { screenshots(dir); return }
        if let dir = ProcessInfo.processInfo.environment["DUALSUB_DEMO"] { demo(dir); return }
        if ProcessInfo.processInfo.environment["DUALSUB_DEMO_LONG"] == "1" { demoLong(); return }
        if let dir = ProcessInfo.processInfo.environment["DUALSUB_SETTINGS_SHOTS"] { settingsShots(dir); return }
        if ProcessInfo.processInfo.environment["DUALSUB_TEST_LANG"] == "1" { languageTest(out); return }
        let seekTo = Double(ProcessInfo.processInfo.environment["DUALSUB_SEEK"] ?? "88") ?? 88
        log("windows: \(NSApp.windows.map { "\($0.title) visible=\($0.isVisible) \($0.frame)" })")
        log("current: \(m.current?.name ?? "nil"), item: \(m.player.currentItem != nil), duration: \(m.duration), status: \(m.status ?? "-"), error: \(m.errorMessage ?? "-")")
        log("sources: ja=\(m.sources[.learn]?.tag ?? "") en=\(m.sources[.support]?.tag ?? ""), embedded=\(m.embedded.map(\.label))")
        m.player.play()
        m.seek(to: seekTo)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            MainActor.assumeIsolated {
                log("offsets: ja=\(m.learnOffsetMs)ms en=\(m.supportOffsetMs)ms note=\(m.offsetNote ?? "-")")
                log("t=\(m.time) playing=\(m.isPlaying) ja=\(m.learnLine ?? "nil") | en=\(m.supportLine ?? "nil")")
                if let learn = m.learnLine {
                    let row = learn.components(separatedBy: "\n").last!
                    let toks = Languages.pack.tokenize(row)
                    log("tokens: \(toks.map(\.text))")
                    let idx = Int(ProcessInfo.processInfo.environment["DUALSUB_TOKEN"] ?? "0") ?? 0
                    if let tok = toks.filter(\.isWord).dropFirst(idx).first {
                        let base = learn.count - row.count
                        m.select(line: learn, lineIndex: 0, start: base + tok.offset, length: tok.text.count)
                        log("clicked '\(tok.text)' → query '\(m.lookupQuery)', \(m.results.count) results, first: \(m.results.first.map { "\($0.headword) [\($0.reading ?? "")] \($0.entry.senses.first?.g.joined(separator: "; ") ?? "")" } ?? "none"), playing=\(m.isPlaying)")
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    MainActor.assumeIsolated {
                        log("after click: playing=\(m.isPlaying)")
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_AI"] == "1" { aiTests(out); return }
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_SELECT"] == "1" { selectTests(out); return }
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_VOCAB"] == "1" { vocabTests(out); return }
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_UI"] == "1" { uiTests(out); return }
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_VOICE"] == "1" { voiceTest(); return }
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_PREP"] == "1" { prepTabs(out); return }
                        snapshot(out)
                        keyTests()
                    }
                }
            }
        }
    }

    static func key(_ chars: String, _ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    static func keyTests() {
        let m = PlayerModel.shared
        dismissRegression()
        speechRegression()
        m.closeLookup()
        let t0 = m.time
        _ = KeyHandler.handle(key("d", 2)); let t1 = m.time
        _ = KeyHandler.handle(key("d", 2)); let t2 = m.time
        _ = KeyHandler.handle(key("a", 0)); let t3 = m.time
        _ = KeyHandler.handle(key("", 124)); let t4 = m.time
        _ = KeyHandler.handle(key("", 123)); let t5 = m.time
        log(String(format: "keys: start %.2f, D→%.2f, D→%.2f, A→%.2f, →%.2f, ←%.2f", t0, t1, t2, t3, t4, t5))
        arrowRegression()
        _ = KeyHandler.handle(key("s", 1)); log(String(format: "S→%.2f ja=%@", m.time, m.learnLine ?? "nil"))
        _ = KeyHandler.handle(key("j", 38)); let learn = m.showLearn
        _ = KeyHandler.handle(key("j", 38))
        _ = KeyHandler.handle(key("e", 14)); let support = m.showSupport
        _ = KeyHandler.handle(key("e", 14))
        let wasPlaying = m.isPlaying
        _ = KeyHandler.handle(key(" ", 49))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                log("J toggled showJA→\(learn), E toggled showEN→\(support); space: playing \(wasPlaying)→\(m.isPlaying)")
                guard let line = m.tracks[.learn]?.cues.first(where: { $0.start > m.time + 5 })?.text, let c = m.cue(for: line) else { log("done"); return }
                let back = m.time
                m.playOriginal(line: line)
                let mid = m.time
                DispatchQueue.main.asyncAfter(deadline: .now() + (c.end - c.start) + 1.0) {
                    MainActor.assumeIsolated {
                        let ok = abs(m.time - back) < 0.3 && !m.isPlaying && mid > back
                        log(String(format: "PLAY ORIGINAL %@: from %.2f jumped to %.2f (cue %.2f–%.2f), back at %.2f playing=%@", ok ? "PASS" : "FAIL",
                                   back, mid, c.start, c.end, m.time, m.isPlaying ? "yes" : "no"))
                        log("done")
                    }
                }
            }
        }
    }

    static func key(_ code: UInt16, shift: Bool) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift, .function, .numericPad] : [.function, .numericPad],
                         timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }

    /// Regression: plain ←/→ must always seek ∓5 s, with or without a subtitle selection;
    /// ⇧←/→ extends a selection only when one exists (else it seeks too).
    /// Regression: the lookup card closes on a click outside it (not on clicks in the card or the
    /// Japanese line), on Esc even while its search box has focus, and when playback resumes.
    static func dismissRegression() {
        let m = PlayerModel.shared
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }), let content = w.contentView else {
            log("DISMISS SKIP: no window"); return
        }
        func openCard() -> Bool {
            guard let learn = m.learnLine, !learn.isEmpty else { return false }
            m.select(line: learn, lineIndex: 0, start: 0, length: 1)
            content.layoutSubtreeIfNeeded()
            return m.lookupOpen
        }
        func click(_ p: CGPoint) -> NSEvent {   // p in SwiftUI global (top-left) coordinates
            NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: p.x, y: content.bounds.height - p.y), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        var fails: [String] = []
        guard openCard() else { log("DISMISS SKIP: no Japanese line on screen"); return }
        // Let SwiftUI lay out the card and report its frame.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let card = OutsideClick.cardFrame, let line = OutsideClick.lineFrame else { log("DISMISS FAIL: card/line frame not reported"); return }
        OutsideClick.handle(click(CGPoint(x: card.midX, y: card.midY)))
        if !m.lookupOpen { fails.append("click inside card closed it") }
        OutsideClick.handle(click(CGPoint(x: line.midX, y: line.midY)))
        if !m.lookupOpen { fails.append("click on Japanese line closed it") }
        let video = CGPoint(x: card.minX > 120 ? 60 : content.bounds.width - 60, y: content.bounds.height * 0.3)
        let wasPlaying = m.isPlaying
        OutsideClick.handle(click(video))
        if m.lookupOpen { fails.append("click on video left it open") }
        if m.isPlaying != wasPlaying { fails.append("click on video toggled playback") }
        // Esc with the card's search field focused.
        _ = openCard()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        func findField(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.isEditable, f.placeholderString == "Look up…" { return f }
            for s in v.subviews { if let f = findField(s) { return f } }
            return nil
        }
        if let f = findField(content) { w.makeFirstResponder(f) } else { fails.append("search field not found") }
        let focused = (w.firstResponder as? NSTextView)?.isEditable == true
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                   characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        _ = KeyHandler.handle(esc)
        if m.lookupOpen { fails.append("Esc with search field focused (\(focused)) left it open") }
        // Resuming playback.
        _ = openCard()
        m.player.play()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if m.lookupOpen { fails.append("resuming playback left it open") }
        log(fails.isEmpty ? "DISMISS PASS: outside click, Esc (search focused=\(focused)) and resume close the lookup; card and line clicks keep it"
                          : "DISMISS FAIL: " + fails.joined(separator: "; "))
    }

    /// P speaks the lookup word (its kana reading) with a ja-JP voice; Explain bullets yield word + reading.
    /// DUALSUB_TEST_PREP=1 (with DUALSUB_AI_MOCK=1): Episode Prep tabs; a click lookup lands in Review. Screenshot per tab.
    static func prepTabs(_ out: String) {
        let m = PlayerModel.shared
        m.closeLookup(); m.player.pause()
        if let learn = m.learnLine, let tok = Languages.pack.tokenize(learn).first(where: \.isWord) {
            m.select(line: learn, lineIndex: 0, start: tok.offset, length: tok.text.count); m.recordLookup()
        }
        m.closeLookup()
        m.openVocab(regenerate: ProcessInfo.processInfo.environment["DUALSUB_PREP_REGEN"] == "1")
        func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        after(4) {
            let st = m.vocabState
            if let e = st?.error { log("PREP error: \(e)") }
            log("PREP tabs: key words \(st?.result?.words.count ?? -1), grammar \(st?.grammar?.count ?? -1), all words \(st?.allWords?.count ?? -1), patterns \(st?.allPatterns?.count ?? -1), review \(m.lookedUp.count) [\(m.lookedUp.map(\.word).joined(separator: ", "))]")
            m.vocabState?.tab = .vocab
            snapshot(out + ".vocab.png")
            m.vocabState?.tab = .all
            after(1) {
                snapshot(out + ".all.png")
                m.vocabState?.tab = .review
                after(1) {
                    snapshot(out + ".review.png")
                    m.vocabState?.tab = .grammar
                    after(1) {
                        snapshot(out + ".grammar.png")
                        // Small pool: a 2-line "episode" must still give a list, not an error.
                        Task {
                            let learn = [Cue(start: 1, end: 3, text: "京都に行ってみたい"), Cue(start: 4, end: 6, text: "紅葉が見頃らしい")]
                            do {
                                let r = try await EpisodeVocab.run(video: URL(fileURLWithPath: "/tmp/tiny.mkv"), learn: learn, support: nil, known: [], count: 20) { _ in }
                                log(r.words.isEmpty ? "SMALL POOL FAIL: no words" : "SMALL POOL PASS: \(r.words.count) words from 2 lines (\(r.words.map(\.word).joined(separator: ", ")))")
                            } catch { log("SMALL POOL FAIL: \(error.localizedDescription)") }
                            log("done")
                        }
                    }
                }
            }
        }
    }

    /// DUALSUB_TEST_VOICE=1: real VOICEVOX synthesis of a few clips, timed.
    static func voiceTest() {
        let m = PlayerModel.shared
        m.closeLookup(); m.player.pause()
        guard Voicevox.shared.usable else { log("VOICEVOX SKIP: state \(Voicevox.shared.state)"); log("done"); return }
        var clips = ["今日はいい天気ですね。", "たべる", m.learnLine ?? "京都に行ってみたい"]
        func next() {
            guard !clips.isEmpty else { log("done"); return }
            let text = clips.removeFirst()
            let t0 = Date()
            Speech.shared.speak(text)
            func poll() {
                let done = Speech.shared.last?.text == text.replacingOccurrences(of: "\n", with: " ") || Speech.shared.speaking == nil
                if !done, Date().timeIntervalSince(t0) < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { poll() } }; return
                }
                let l = Speech.shared.last
                log(l?.voice.hasPrefix("voicevox") == true && l?.text == text.replacingOccurrences(of: "\n", with: " ")
                    ? String(format: "VOICEVOX PASS: '%@' in %.2f s (%@)", text, Date().timeIntervalSince(t0), l!.voice)
                    : "VOICEVOX FAIL: '\(text)' state \(Voicevox.shared.state), last \(String(describing: l))")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { MainActor.assumeIsolated { Speech.shared.stop(); next() } }
            }
            poll()
        }
        next()
    }

    static func speechRegression() {
        let m = PlayerModel.shared
        var fails: [String] = []
        m.closeLookup()
        m.lookup(phrase: "食べられなかった")
        _ = KeyHandler.handle(key("p", 35))
        Speech.shared.stop()
        if Speech.shared.lastRequest != "たべる" { fails.append("P on lookup spoke \(Speech.shared.lastRequest ?? "nothing") (want たべる)") }
        if !Voicevox.shared.usable, Speech.shared.last?.language != Languages.learningInfo.voiceLocale { fails.append("voice language \(Speech.shared.last?.language ?? "-")") }
        m.closeLookup()
        if let learn = m.learnLine {
            Speech.shared.speak(learn); Speech.shared.stop()
            if Speech.shared.lastRequest?.contains(where: Languages.pack.isLearningChar) != true { fails.append("line speech text not Japanese") }
        }
        let head = MarkdownExplanation.learningHead("**ひき肉** (ひきにく) — ground meat")
        if head?.0 != "ひき肉" || head?.1 != "ひきにく" { fails.append("japaneseHead parse \(String(describing: head))") }
        if MarkdownExplanation.learningHead("**Translation:** hi") != nil { fails.append("japaneseHead matched English") }
        log("voice: \(Speech.voiceDescription) [\(Speech.shared.last?.voice ?? "-")]")

        log(fails.isEmpty ? "SPEECH PASS: P speaks lookup reading たべる with ja-JP voice; lines and Explain bullets speakable" : "SPEECH FAIL: " + fails.joined(separator: "; "))
    }

    static func arrowRegression() {
        let m = PlayerModel.shared
        var fails: [String] = []
        func check(_ name: String, _ ev: NSEvent, expectDelta: Double) {
            let before = m.time
            let handled = KeyHandler.handle(ev)
            let d = m.time - before
            if !handled || abs(d - expectDelta) > 0.05 { fails.append(String(format: "%@ Δ%.2f (want %.0f, handled %@)", name, d, expectDelta, handled ? "yes" : "no")) }
        }
        m.closeLookup()
        if m.time < 20 { m.seek(to: 30) }
        check("← no selection", key(123, shift: false), expectDelta: -5)
        check("→ no selection", key(124, shift: false), expectDelta: 5)
        check("⇧← no selection", key(123, shift: true), expectDelta: -5)
        check("⇧→ no selection", key(124, shift: true), expectDelta: 5)
        let line = "テスト行です"
        m.selectRange(line: line, lineIndex: 0, start: 2, length: 1)
        check("⇧→ with selection", key(124, shift: true), expectDelta: 0)
        if m.selection?.length != 2 { fails.append("⇧→ did not extend selection (len \(m.selection?.length ?? -1))") }
        check("⇧← with selection", key(123, shift: true), expectDelta: 0)
        if m.selection?.length != 1 { fails.append("⇧← did not shrink selection (len \(m.selection?.length ?? -1))") }
        check("← with selection", key(123, shift: false), expectDelta: -5)
        check("→ with selection", key(124, shift: false), expectDelta: 5)
        m.closeLookup()
        log(fails.isEmpty ? "ARROWS PASS: ←/→ seek ∓5 s with and without selection; ⇧←/→ extend selection" : "ARROWS FAIL: " + fails.joined(separator: "; "))
    }

    /// V opens Episode Vocab (cached or generated), example click seeks, V again closes.
    /// DUALSUB_TEST_UI=1 (with DUALSUB_AI_MOCK=1): every key in the Shortcuts list is handled, and every
    /// button-like control on screen (toolbar, lookup card, Episode Prep, Shortcuts popover) has a tooltip.
    static func uiTests(_ out: String) {
        let m = PlayerModel.shared
        m.closeLookup()
        var unhandled: [String] = []
        for g in ShortcutGroup.all { for s in g.items {
            guard let t = s.test else { continue }
            let flags: NSEvent.ModifierFlags = t.shift ? [.shift] : []
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                     characters: t.chars, charactersIgnoringModifiers: t.chars == "}" ? "]" : t.chars,
                                     isARepeat: false, keyCode: t.code)!
            if t.chars == "f" || t.code == 53 { continue }   // F: checked below (animation); Esc: checked with ?   // full screen: checked separately below (animation)
            let wasJA = m.showLearn, learn = m.learnOffsetMs, support = m.supportOffsetMs, playing = m.isPlaying
            if !KeyHandler.handle(e) { unhandled.append(s.keys) }
            // undo side effects
            m.showLearn = wasJA; m.adjustOffset(.learn, by: learn - m.learnOffsetMs); m.adjustOffset(.support, by: support - m.supportOffsetMs)
            if m.isPlaying != playing { m.togglePlay() }
            m.closeExplain(); m.closeVocab(); m.showShortcuts = false; Speech.shared.stop()
        } }
        let wasFS = NSApp.windows.contains { $0.styleMask.contains(.fullScreen) }
        if !KeyHandler.handle(key("f", 3)) { unhandled.append("F") }
        _ = KeyHandler.handle(key("?", 44)); let qOpens = m.showShortcuts
        _ = KeyHandler.handle(key("", 53)); let escCloses = !m.showShortcuts
        log(unhandled.isEmpty && qOpens && escCloses ? "SHORTCUTS PASS: every listed key is handled; ? opens the list, Esc closes it"
            : "SHORTCUTS FAIL: unhandled \(unhandled), ? opens=\(qOpens), Esc closes=\(escCloses)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated {
            if NSApp.windows.contains(where: { $0.styleMask.contains(.fullScreen) }) != wasFS { _ = KeyHandler.handle(key("f", 3)) }
            m.player.pause()
            if let learn = m.learnLine, let tok = Languages.pack.tokenize(learn).first(where: \.isWord) { m.select(line: learn, lineIndex: 0, start: tok.offset, length: tok.text.count) }
            m.showShortcuts = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { MainActor.assumeIsolated {
                // Toolbar buttons: the tooltip lives on the NSToolbarItem. (SwiftUI's .help elsewhere isn't visible
                // to AppKit or accessibility, so scripts/check-tooltips.py checks those in the source instead.)
                var missing: [String] = [], checked = 0
                for w in NSApp.windows where w.isVisible {
                    for item in w.toolbar?.items ?? [] where item.view != nil {
                        checked += 1
                        let button = item.view?.subviews.first as? NSButton
                        let tip = button?.toolTip ?? item.toolTip ?? ""
                        if tip.isEmpty { missing.append(item.label.isEmpty ? item.itemIdentifier.rawValue : item.label) }
                        else { log("  toolbar '\(item.label)': \(tip)") }
                    }
                }
                snapshot(out)
                if let pop = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }),
                   let v = pop.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + ".shortcuts.png"))
                }
                log(missing.isEmpty && checked > 0 ? "TOOLTIPS PASS: \(checked) toolbar buttons all have a tooltip"
                    : "TOOLTIPS FAIL: \(checked) toolbar items, no tooltip on \(missing)")
                m.showShortcuts = false; m.closeVocab(); m.closeLookup()
                log("done")
            } }
        } }
    }

    static func vocabTests(_ out: String) {
        let m = PlayerModel.shared
        m.closeLookup()
        _ = KeyHandler.handle(key("v", 9))
        let t0 = Date()
        func poll() {
            let st = m.vocabState
            if st?.loading == true || st?.grammarLoading == true, Date().timeIntervalSince(t0) < 170 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { poll() } }
                return
            }
            log(String(format: "V +%.1fs → panel=%@ cached=%@ error=%@ words=%d playing=%@", Date().timeIntervalSince(t0),
                       st == nil ? "closed" : "open", st?.fromCache == true ? "yes" : "no", st?.error ?? "-", st?.result?.words.count ?? 0,
                       m.isPlaying ? "yes" : "no"))
            for (i, w) in (st?.result?.words ?? []).enumerated() { log("  \(i + 1). \(w.word) (\(w.reading)) \(w.level) — \(w.meaning)") }
            log("grammar: \(st?.grammar?.count ?? 0) points, error=\(st?.grammarError ?? "-"), saved with grammar=\(m.current.flatMap { EpisodeVocab.cached($0.url)?.grammar?.count } ?? 0)")
            for (i, g) in (st?.grammar ?? []).enumerated() { log("  G\(i + 1). \(g.pattern) [\(g.register)] — \(g.examples.count) examples, hits \(g.examples.compactMap(\.hit))") }
            m.vocabState?.tab = .grammar
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                MainActor.assumeIsolated {
                    snapshot(out)
                    log("after V: playing=\(m.isPlaying)")
                    if let e = st?.result?.words.first?.examples.first {
                        m.jump(to: e)
                        log(String(format: "jump to example %.2f → time %.2f (ja offset %d ms)", e.start, m.time, m.learnOffsetMs))
                    }
                    _ = KeyHandler.handle(key("v", 9))
                    log("V again → panel \(m.vocabState == nil ? "closed" : "still open")")
                    log("done")
                }
            }
        }
        poll()
    }

    static func aiTests(_ out: String) {
        let m = PlayerModel.shared
        let cmdC = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!
        _ = KeyHandler.handle(cmdC)
        log("⌘C with selection → pasteboard: \(NSPasteboard.general.string(forType: .string) ?? "nil")")
        m.closeLookup()
        _ = KeyHandler.handle(cmdC)
        log("⌘C without selection → pasteboard: \(NSPasteboard.general.string(forType: .string)?.replacingOccurrences(of: "\n", with: " / ") ?? "nil")")
        if let learn = m.learnLine { m.selectRange(line: learn, lineIndex: 0, start: 1, length: 4) }
        _ = KeyHandler.handle(cmdC)
        log("⌘C after drag-style range select → pasteboard: \(NSPasteboard.general.string(forType: .string) ?? "nil")")
        m.closeLookup()
        log("before G: prefetch=\(m.prefetchExplain) prefetchKey=\(m.prefetchKey ?? "-") jobs=\(m.explainJobs.count) playing=\(m.isPlaying)")
        _ = KeyHandler.handle(key("g", 5))
        let t0 = Date()
        var snapped = false
        func poll() {
            let st = m.explainState
            let dt = Date().timeIntervalSince(t0)
            log(String(format: "G +%.1fs", dt) + " → loading=\(st?.loading ?? false) error=\(st?.error ?? "-") chars=\(st?.text.count ?? 0) timing=\(st?.timing?.summary ?? "-") ready=\(st?.timing?.launch ?? -1) text=\(st?.text.prefix(90).replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
            if !snapped, (st?.text.count ?? 0) > 150 { snapshot(out.replacingOccurrences(of: ".png", with: "-partial.png")); snapped = true }
            if st?.loading == false || dt > 40 {
                log("explain line=\(st?.line.replacingOccurrences(of: "\n", with: " / ") ?? "nil") playing=\(m.isPlaying)")
                snapshot(out); log("done"); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { poll() } }
        }
        poll()
    }

    /// Drives the subtitle with real (synthetic) mouse events: drag across the row break,
    /// double-click, triple-click, shift-click and ⇧→.
    static func selectTests(_ out: String) {
        let m = PlayerModel.shared
        m.closeLookup()
        guard let learn = m.learnLine, let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }),
              let content = w.contentView else { log("select: no line/window"); log("done"); return }
        let frames = LearningLine.debugFrames
        let chars = Array(learn)
        log("select: line=\(learn.replacingOccurrences(of: "\n", with: " / ")) frames=\(frames.count) rows y=\(Set(frames.values.map { Int($0.midY) }).sorted())")
        func pt(_ i: Int, dx: CGFloat = 0) -> NSPoint {
            let f = frames[i]!
            return NSPoint(x: f.midX + dx, y: content.bounds.height - f.midY)   // SwiftUI global (top-left) → window (bottom-left)
        }
        var t = ProcessInfo.processInfo.systemUptime
        func send(_ type: NSEvent.EventType, _ p: NSPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
            t += 0.02
            let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: t, windowNumber: w.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            NSApp.postEvent(e, atStart: false)
        }
        func click(_ i: Int, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
            for c in 1...clicks { send(.leftMouseDown, pt(i), clicks: c, flags: flags); send(.leftMouseUp, pt(i), clicks: c, flags: flags) }
        }
        let sel = { "'\(m.selectedText)' query='\(m.lookupQuery)' results=\(m.results.count)" }
        // 1. Drag from the 2nd-to-last character of row 1 to the 2nd character of row 2.
        guard let nl = chars.firstIndex(of: "\n") else { log("select: single-row line, skipping drag test"); snapshot(out); log("done"); return }
        let a = nl - 4, b = nl + 2
        send(.leftMouseDown, pt(a))
        for k in 1...8 {
            let p0 = pt(a), p1 = pt(b)
            send(.leftMouseDragged, NSPoint(x: p0.x + (p1.x - p0.x) * CGFloat(k) / 8, y: p0.y + (p1.y - p0.y) * CGFloat(k) / 8))
        }
        send(.leftMouseUp, pt(b))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated {
            log("drag \(a)→\(b) across the row break → \(sel())")
            snapshot(out.replacingOccurrences(of: ".png", with: "-drag.png"))
            m.extendSelection(by: 1); log("⇧→ → \(sel())")
            m.extendSelection(by: -1); m.extendSelection(by: -1); log("⇧← ⇧← → \(sel())")
            m.closeLookup()
            click(nl + 1, clicks: 2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                log("double-click row 2 start → \(sel())")
                click(nl + 4, flags: .shift)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                    log("shift-click → \(sel())")
                    m.closeLookup()
                    click(2, clicks: 3)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                        log("triple-click → \(sel())")
                        snapshot(out)
                        log("done")
                    } }
                } }
            } }
        } }
    }

    /// DUALSUB_SETTINGS_SHOTS=<dir>: one PNG per Settings tab (settings-<tab>.png).
    static func settingsShots(_ dir: String) {
        let m = PlayerModel.shared
        var tabs = SettingsTab.allCases
        func next() {
            guard let t = tabs.first else { log("done"); return }
            tabs.removeFirst()
            UserDefaults.standard.set(t.rawValue, forKey: "settingsTab")
            let host = NSHostingView(rootView: SettingsView().environmentObject(m))
            host.frame = NSRect(x: 0, y: 0, width: 600, height: 560)
            let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            w.title = "Settings"
            w.contentView = host
            w.orderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                MainActor.assumeIsolated {
                    let id = CGWindowID(w.windowNumber)
                    if let img = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .bestResolution]) {
                        let out = dir + "/settings-\(t.rawValue).png"
                        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                        log("saved \(out)")
                    }
                    w.orderOut(nil)
                    next()
                }
            }
        }
        next()
    }

    /// DUALSUB_TEST_LANG=1 (with DUALSUB_AI_MOCK=1, on a folder whose subtitles are <name>.es.srt + <name>.en.srt):
    /// the folder is offered as Spanish, accepting switches the roles, and lookup, prompts, voice and Episode Prep
    /// follow the learning language without a language pack. Restores the folder's pair at the end.
    static func languageTest(_ out: String) {
        let m = PlayerModel.shared
        func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } } }
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String) { log("\(name) \(ok ? "PASS" : "FAIL"): \(detail)"); if !ok { fails += 1 } }
        let s = m.languageSuggestion
        check("LANG DETECT", s?.learning == "es" && s?.support == "en", "suggested \(s?.label ?? "nothing") (default \(Languages.defaultPair.label))")
        guard let s else { log("done"); return }
        m.setFolderPair(s)
        after(2.5) {
            m.player.pause(); m.seek(to: 10)
            after(1.2) {
                check("LANG ROLES", Languages.learning == "es" && (m.learnLine ?? "").contains("Kioto") && (m.supportLine ?? "").contains("Kyoto"),
                      "learning=\(Languages.learning) top='\(m.learnLine ?? "nil")' bottom='\(m.supportLine ?? "nil")'")
                check("LANG LABELS", SubLang.learn.label == "Spanish" && Languages.learnTag == "ES", "toggles \(Languages.learnTag)/\(Languages.supportTag), roles \(SubLang.learn.label)/\(SubLang.support.label)")
                if let line = m.learnLine, let tok = Languages.pack.tokenize(line).first(where: { $0.text == "Kioto" }) {
                    m.select(line: line, lineIndex: 0, start: tok.offset, length: tok.text.count)
                    check("LANG LOOKUP", m.lookupQuery == "Kioto" && m.results.isEmpty, "query '\(m.lookupQuery)', \(m.results.count) dictionary results (no Spanish dictionary: the card offers Explain)")
                } else { check("LANG LOOKUP", false, "no token Kioto in \(Languages.pack.tokenize(m.learnLine ?? "").map(\.text))") }
                m.closeLookup()
                let prompts = [Prompts.translateInstructions(title: "t"), EpisodeVocab.instructions(count: 5), EpisodeGrammar.instructions(count: 5)]
                let leaks = ["Japanese", "JMdict", "hiragana", "N5", "〜", "kanji"].filter { w in prompts.contains { $0.contains(w) } }
                check("LANG PROMPTS", prompts.allSatisfy { $0.contains("Spanish") } && leaks.isEmpty && !prompts.contains { $0.contains("{") && $0.contains("}") && $0.range(of: "\\{[A-Z_]+\\}", options: .regularExpression) != nil },
                      "translate and Episode Prep prompts name Spanish (Explain is the bare line + \"Explain this grammar\"); Japanese-only words found: \(leaks.isEmpty ? "none" : leaks.joined(separator: ", "))")
                Speech.shared.speak("Hola")
                after(0.5) {
                    check("LANG VOICE", Speech.shared.last?.language.hasPrefix("es") == true, "spoke with \(Speech.shared.last?.language ?? "nil") (\(Speech.voiceDescription))")
                    Speech.shared.stop()
                    m.openVocab(regenerate: true)
                    after(4) {
                        let st = m.vocabState
                        check("LANG PREP", (st?.result?.words.count ?? 0) > 0 && (st?.allWords?.count ?? 0) > 0 && st?.error == nil,
                              "key words \(st?.result?.words.count ?? -1) [\(st?.result?.words.prefix(5).map(\.word).joined(separator: ", ") ?? "")], all words \(st?.allWords?.count ?? -1), patterns \(st?.allPatterns?.count ?? -1), error \(st?.error ?? "none")")
                        snapshot(out + ".prep.png")
                        m.closeVocab()
                        m.seek(to: 10)
                        after(1) {
                            m.explainCurrentLine()
                            after(3) {
                                let text = m.explainState?.text ?? ""
                                check("LANG EXPLAIN", !text.isEmpty && m.explainState?.error == nil, "\(text.prefix(80).replacingOccurrences(of: "\n", with: " "))…")
                                snapshot(out)
                                m.closeExplain()
                                if let f = m.folder { Languages.setPair(nil, forFolder: f.path) }
                                log(fails == 0 ? "LANG ALL PASS" : "LANG \(fails) FAILED")
                                log("done")
                            }
                        }
                    }
                }
            }
        }
    }

    static func snapshot(_ out: String) {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 300 }) else {
            log("no window to snapshot"); return
        }
        let id = CGWindowID(w.windowNumber)
        if let img = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .bestResolution]) {
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            log("saved window snapshot \(img.width)x\(img.height) → \(out)")
        } else {
            log("CGWindowListCreateImage failed")
        }
    }
}
