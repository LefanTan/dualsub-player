import AVFoundation
import AppKit
import SwiftUI

/// Japanese text-to-speech for words and lines (lookup card, Explain, Episode Vocab, P key).
@MainActor
final class Speech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = Speech()
    private let synth = AVSpeechSynthesizer()
    @Published private(set) var speaking: String?
    /// Last utterance (text, voice identifier, rate), for the self-test.
    private(set) var last: (text: String, voice: String, language: String, rate: Float)?

    static var slow: Bool {
        get { UserDefaults.standard.bool(forKey: "speechSlow") }
        set { UserDefaults.standard.set(newValue, forKey: "speechSlow") }
    }

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Whether the learning language's own natural voice engine (VOICEVOX for Japanese) is ready to use.
    static var naturalVoice: Bool { Languages.pack.hasNaturalVoice && Voicevox.shared.usable }

    /// The best installed system voice for the learning language: premium, then enhanced, then the default
    /// (the pack's preferred voices first among equals).
    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let locale = Languages.learningInfo.voiceLocale, code = Languages.learning
        let all = AVSpeechSynthesisVoice.speechVoices()
        let exact = all.filter { $0.language == locale }
        let voices = exact.isEmpty ? all.filter { $0.language.hasPrefix(code + "-") } : exact
        return voices.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return rank(a) < rank(b)
        } ?? AVSpeechSynthesisVoice(language: locale)
    }

    private static func rank(_ v: AVSpeechSynthesisVoice) -> Int {
        let p = Languages.pack.preferredVoices
        let score = p.enumerated().reduce(0) { acc, e in acc + (v.name.hasPrefix(e.element) ? (p.count - e.offset) : 0) }
        return score + (v.identifier.contains("siri") ? 0 : 1)
    }

    static var voiceDescription: String {
        if naturalVoice { return "VOICEVOX · \(Voicevox.shared.voice.name)" }
        guard let v = bestVoice() else { return "No \(Languages.learningInfo.name) voice installed" }
        let q = v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : "Default (basic quality)"
        return "\(v.name) · \(q)"
    }

    /// All installed Apple voices for the learning language, best first.
    static func systemVoices() -> [AVSpeechSynthesisVoice] {
        let code = Languages.learning
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code + "-") || $0.language == code }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.name < $1.name }
    }

    static var hasGoodVoice: Bool { (bestVoice()?.quality.rawValue ?? 0) >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue }

    /// Speaks `reading` when given (kana, so kanji are never misread), else `text`. Pauses the video.
    func speak(_ text: String, reading: String? = nil, slow: Bool? = nil) {
        let say = (reading?.isEmpty == false ? reading! : text)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[（(][^）)]{1,12}[）)]", with: "", options: .regularExpression)   // speaker labels
            .trimmingCharacters(in: .whitespaces)
        guard !say.isEmpty else { return }
        lastRequest = say
        let m = PlayerModel.shared
        if m.isPlaying { m.player.pause() }
        stopAll()
        let isSlow = slow ?? Self.slow
        offerNaturalVoiceOnce()
        let vv = Voicevox.shared
        if Self.naturalVoice {
            speaking = text
            let t0 = Date()
            vv.synthesize(say, slow: isSlow) { [weak self] r in
                guard let self, self.speaking == text else { return }
                switch r {
                case .success(let wav):
                    self.lastLatency = Date().timeIntervalSince(t0)
                    self.last = (say, "voicevox:\(vv.voiceStyle)", Languages.learningInfo.voiceLocale, isSlow ? 0.75 : 1)
                    self.player = try? AVAudioPlayer(data: wav)
                    self.player?.delegate = self
                    if self.player?.play() != true { self.speakWithSystem(say, text: text, slow: isSlow) }
                case .failure(let e):
                    NSLog("DualSub VOICEVOX error: %@ (falling back to the system voice)", e.localizedDescription)
                    self.speakWithSystem(say, text: text, slow: isSlow)
                }
            }
            return
        }
        speakWithSystem(say, text: text, slow: isSlow)
    }

    private var player: AVAudioPlayer?
    /// What the last speak() call asked to say (set at once, before any async synthesis; for the self-test).
    private(set) var lastRequest: String?
    /// Seconds from click to audio for the last VOICEVOX clip (self-test / Settings).
    private(set) var lastLatency: Double?

    private func stopAll() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        player?.stop(); player = nil
    }

    /// The first time a speaker is used with only Apple's basic voice, offer the natural VOICEVOX voice.
    private func offerNaturalVoiceOnce() {
        guard Languages.pack.hasNaturalVoice, !Voicevox.isInstalled, !Voicevox.declined, !Self.hasGoodVoice,
              ProcessInfo.processInfo.environment["DUALSUB_SELFTEST"] == nil else { return }
        if case .downloading = Voicevox.shared.state { return }
        let a = NSAlert()
        a.messageText = "Use a natural \(Languages.learnName) voice?"
        a.informativeText = """
        This Mac only has Apple's basic \(Languages.learnName) voice. DualSub can download VOICEVOX, a free \(Languages.learnName) voice engine \
        that runs on your Mac and sounds much more natural (about \(Voicevox.totalDownloadMB) MB from github.com/VOICEVOX and \
        the Open JTalk dictionary; saved in Application Support, removable in Settings).

        Voices: No.7 (announcer) and 玄野武宏. Credit: VOICEVOX:No.7, VOICEVOX:玄野武宏.
        """
        a.addButton(withTitle: "Download (\(Voicevox.totalDownloadMB) MB)")
        a.addButton(withTitle: "Not Now")
        if a.runModal() == .alertFirstButtonReturn { Voicevox.shared.download(); PlayerModel.shared.flash("Downloading the natural voice… (see Settings)") }
        else { Voicevox.declined = true }
    }

    private func speakWithSystem(_ say: String, text: String, slow isSlow: Bool) {
        let u = AVSpeechUtterance(string: say)
        u.voice = Self.bestVoice()
        u.rate = isSlow ? AVSpeechUtteranceDefaultSpeechRate * 0.7 : AVSpeechUtteranceDefaultSpeechRate
        last = (say, u.voice?.identifier ?? "-", u.voice?.language ?? "-", u.rate)
        speaking = text
        synth.speak(u)
    }

    func stop() { stopAll(); speaking = nil }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) {
        Task { @MainActor in self.speaking = nil }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = nil }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = nil }
    }

    static func openVoiceSettings() {
        let urls = ["x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
                    "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent"]
        for s in urls { if let u = URL(string: s), NSWorkspace.shared.open(u) { return } }
    }
}

/// Small speaker button: click speaks; right-click offers slow / normal speed.
struct SpeakButton: View {
    var text: String
    var reading: String? = nil
    var size: CGFloat = 13
    @ObservedObject private var speech = Speech.shared

    var body: some View {
        Button { Speech.shared.speak(text, reading: reading) } label: {
            Image(systemName: speech.speaking == text ? "speaker.wave.2.fill" : "speaker.wave.2")
                .font(.system(size: size))
        }
        .buttonStyle(.borderless)
        .help("Hear the pronunciation (P) · right-click for slow")
        .contextMenu {
            Button("Speak Slowly") { Speech.shared.speak(text, reading: reading, slow: true) }
            Button("Speak at Normal Speed") { Speech.shared.speak(text, reading: reading, slow: false) }
            Divider()
            Toggle("Always Speak Slowly", isOn: Binding(get: { Speech.slow }, set: { Speech.slow = $0 }))
        }
    }
}

extension PlayerModel {
    /// P: the lookup card's top word, else the Explain line, else the line on screen.
    func speakCurrent() {
        if lookupOpen, let r = results.first {
            Speech.shared.speak(r.headword, reading: r.reading ?? (r.entry.kanji.isEmpty ? nil : r.entry.kana.first))
        } else if lookupOpen, !selectedText.isEmpty {
            Speech.shared.speak(selectedText)
        } else if let line = explainState?.line {
            Speech.shared.speak(line)
        } else if let line = learnLine ?? lastJaLineForSpeech {
            Speech.shared.speak(line)
        } else {
            flash("No \(Languages.learnName) line to speak")
        }
    }

    private var lastJaLineForSpeech: String? { tracks[.learn]?.cues.last(where: { $0.start <= time - Double(learnOffsetMs) / 1000 })?.text }

    /// The Japanese cue whose text is `line` (or contains it).
    func cue(for line: String) -> Cue? {
        guard let cues = tracks[.learn]?.cues else { return nil }
        return cues.first(where: { $0.text == line }) ?? cues.first(where: { $0.text.contains(line) || line.contains($0.text) })
    }

    /// Replays a subtitle line's audio from the episode, then returns to where you were, paused.
    func playOriginal(line: String) {
        guard let c = cue(for: line) else { flash("Couldn't find this line in the episode"); return }
        Speech.shared.stop()
        let back = time
        let off = Double(learnOffsetMs) / 1000
        let token = UUID()
        originalClipToken = token
        seek(to: max(0, c.start + off - 0.15))
        player.play()
        let length = max(0.6, c.end - c.start) + 0.35
        DispatchQueue.main.asyncAfter(deadline: .now() + length) {
            MainActor.assumeIsolated {
                guard self.originalClipToken == token else { return }
                self.originalClipToken = nil
                self.player.pause()
                self.seek(to: back)
            }
        }
    }
}
