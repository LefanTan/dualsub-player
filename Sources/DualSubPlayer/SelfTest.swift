import AppKit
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

    static func run(out: String) {
        let m = PlayerModel.shared
        let seekTo = Double(ProcessInfo.processInfo.environment["DUALSUB_SEEK"] ?? "88") ?? 88
        log("windows: \(NSApp.windows.map { "\($0.title) visible=\($0.isVisible) \($0.frame)" })")
        log("current: \(m.current?.name ?? "nil"), item: \(m.player.currentItem != nil), duration: \(m.duration), status: \(m.status ?? "-"), error: \(m.errorMessage ?? "-")")
        log("sources: ja=\(m.sources[.ja]?.tag ?? "") en=\(m.sources[.en]?.tag ?? ""), embedded=\(m.embedded.map(\.label))")
        m.player.play()
        m.seek(to: seekTo)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            MainActor.assumeIsolated {
                log("offsets: ja=\(m.jaOffsetMs)ms en=\(m.enOffsetMs)ms note=\(m.offsetNote ?? "-")")
                log("t=\(m.time) playing=\(m.isPlaying) ja=\(m.jaLine ?? "nil") | en=\(m.enLine ?? "nil")")
                if let ja = m.jaLine {
                    let row = ja.components(separatedBy: "\n").last!
                    let toks = JMDict.tokenize(row)
                    log("tokens: \(toks.map(\.text))")
                    let idx = Int(ProcessInfo.processInfo.environment["DUALSUB_TOKEN"] ?? "0") ?? 0
                    if let tok = toks.filter(\.isWord).dropFirst(idx).first {
                        let rows = ja.components(separatedBy: "\n")
                        m.select(line: row, lineIndex: rows.count - 1, start: tok.offset, length: tok.text.count)
                        log("clicked '\(tok.text)' → query '\(m.lookupQuery)', \(m.results.count) results, first: \(m.results.first.map { "\($0.headword) [\($0.reading ?? "")] \($0.entry.senses.first?.g.joined(separator: "; ") ?? "")" } ?? "none"), playing=\(m.isPlaying)")
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    MainActor.assumeIsolated {
                        log("after click: playing=\(m.isPlaying)")
                        if ProcessInfo.processInfo.environment["DUALSUB_TEST_AI"] == "1" { aiTests(out); return }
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
        m.closeLookup()
        let t0 = m.time
        _ = KeyHandler.handle(key("d", 2)); let t1 = m.time
        _ = KeyHandler.handle(key("d", 2)); let t2 = m.time
        _ = KeyHandler.handle(key("a", 0)); let t3 = m.time
        _ = KeyHandler.handle(key("", 124)); let t4 = m.time
        _ = KeyHandler.handle(key("", 123)); let t5 = m.time
        log(String(format: "keys: start %.2f, D→%.2f, D→%.2f, A→%.2f, →%.2f, ←%.2f", t0, t1, t2, t3, t4, t5))
        _ = KeyHandler.handle(key("s", 1)); log(String(format: "S→%.2f ja=%@", m.time, m.jaLine ?? "nil"))
        _ = KeyHandler.handle(key("j", 38)); let ja = m.showJA
        _ = KeyHandler.handle(key("j", 38))
        _ = KeyHandler.handle(key("e", 14)); let en = m.showEN
        _ = KeyHandler.handle(key("e", 14))
        let wasPlaying = m.isPlaying
        _ = KeyHandler.handle(key(" ", 49))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                log("J toggled showJA→\(ja), E toggled showEN→\(en); space: playing \(wasPlaying)→\(m.isPlaying)")
                log("done")
            }
        }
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
        if let ja = m.jaLine { m.selectRange(line: ja.components(separatedBy: "\n").last!, lineIndex: ja.components(separatedBy: "\n").count - 1, start: 1, length: 4) }
        _ = KeyHandler.handle(cmdC)
        log("⌘C after drag-style range select → pasteboard: \(NSPasteboard.general.string(forType: .string) ?? "nil")")
        m.closeLookup()
        _ = KeyHandler.handle(key("g", 5))
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(ProcessInfo.processInfo.environment["DUALSUB_AI_WAIT"] ?? "4") ?? 4)) {
            MainActor.assumeIsolated {
                let st = m.explainState
                log("G → explain line=\(st?.line.replacingOccurrences(of: "\n", with: " / ") ?? "nil") loading=\(st?.loading ?? false) error=\(st?.error ?? "-") translation=\(st?.result?.translation ?? "-") grammar=\(st?.result?.grammar.count ?? 0) playing=\(m.isPlaying)")
                snapshot(out)
                log("done")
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
