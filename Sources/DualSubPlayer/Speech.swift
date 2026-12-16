import AVFoundation
import AppKit
import SwiftUI

/// Japanese text-to-speech for words and lines (lookup card, Explain, Episode Vocab, P key).
@MainActor
final class Speech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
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

    /// The best installed Japanese voice: premium, then enhanced, then the default (Kyoko first among equals).
    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let ja = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "ja-JP" }
        return ja.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return rank(a) < rank(b)
        } ?? AVSpeechSynthesisVoice(language: "ja-JP")
    }

    private static func rank(_ v: AVSpeechSynthesisVoice) -> Int {
        (v.name.hasPrefix("Kyoko") ? 2 : 0) + (v.name.hasPrefix("Otoya") ? 1 : 0) + (v.identifier.contains("siri") ? 0 : 1)
    }

    static var voiceDescription: String {
        guard let v = bestVoice() else { return "No Japanese voice installed" }
        let q = v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : "Default (basic quality)"
        return "\(v.name) · \(q)"
    }

    static var hasGoodVoice: Bool { (bestVoice()?.quality.rawValue ?? 0) >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue }

    /// Speaks `reading` when given (kana, so kanji are never misread), else `text`. Pauses the video.
    func speak(_ text: String, reading: String? = nil, slow: Bool? = nil) {
        let say = (reading?.isEmpty == false ? reading! : text)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[（(][^）)]{1,12}[）)]", with: "", options: .regularExpression)   // speaker labels
            .trimmingCharacters(in: .whitespaces)
        guard !say.isEmpty else { return }
        let m = PlayerModel.shared
        if m.isPlaying { m.player.pause() }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: say)
        u.voice = Self.bestVoice()
        let isSlow = slow ?? Self.slow
        u.rate = isSlow ? AVSpeechUtteranceDefaultSpeechRate * 0.7 : AVSpeechUtteranceDefaultSpeechRate
        last = (say, u.voice?.identifier ?? "-", u.voice?.language ?? "-", u.rate)
        speaking = text
        synth.speak(u)
    }

    func stop() { synth.stopSpeaking(at: .immediate); speaking = nil }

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
        } else if let line = jaLine ?? lastJaLineForSpeech {
            Speech.shared.speak(line)
        } else {
            flash("No Japanese line to speak")
        }
    }

    private var lastJaLineForSpeech: String? { tracks[.ja]?.cues.last(where: { $0.start <= time - Double(jaOffsetMs) / 1000 })?.text }

    /// The Japanese cue whose text is `line` (or contains it).
    func cue(for line: String) -> Cue? {
        guard let cues = tracks[.ja]?.cues else { return nil }
        return cues.first(where: { $0.text == line }) ?? cues.first(where: { $0.text.contains(line) || line.contains($0.text) })
    }

    /// Replays a subtitle line's audio from the episode, then returns to where you were, paused.
    func playOriginal(line: String) {
        guard let c = cue(for: line) else { flash("Couldn't find this line in the episode"); return }
        Speech.shared.stop()
        let back = time
        let off = Double(jaOffsetMs) / 1000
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
