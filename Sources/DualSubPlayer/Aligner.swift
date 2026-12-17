import AVFoundation
import Foundation

/// Estimates a constant timing offset for a subtitle track, either against the
/// speech in the audio (preferred) or against another subtitle track.
/// The returned offset is in seconds and is meant to be *added* to cue times
/// (negative = show the subtitles earlier).
enum Aligner {
    struct Estimate: CustomStringConvertible {
        var offset: Double
        var confidence: Double   // 0…1-ish: how much the best offset stands out
        var method: String
        var description: String { String(format: "%+.2fs (%@, confidence %.2f)", offset, method, confidence) }
    }

    static let frame = 0.02  // 20 ms energy frames

    /// Log-energy envelope of the first audio track (mono, 8 kHz), one value per 20 ms.
    static func envelope(of url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(out)
        reader.startReading()
        let perFrame = Int(8000 * frame)
        var env: [Float] = []
        env.reserveCapacity(80_000)
        var acc: Double = 0
        var n = 0
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            var len = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr,
                  let ptr else { continue }
            ptr.withMemoryRebound(to: Int16.self, capacity: len / 2) { s in
                for i in 0..<(len / 2) {
                    let v = Double(s[i]); acc += v * v; n += 1
                    if n == perFrame { env.append(Float(log10(acc / Double(n) + 1))); acc = 0; n = 0 }
                }
            }
        }
        return env
    }

    /// Finds the offset at which cue starts line up with rises in audio energy
    /// and cue ends with falls.
    static func alignToAudio(_ cues: [Cue], envelope env: [Float], range: Double = 4) -> Estimate? {
        guard env.count > 500, cues.count > 20 else { return nil }
        // Prefix sums for fast window means.
        var prefix = [Double](repeating: 0, count: env.count + 1)
        for i in 0..<env.count { prefix[i + 1] = prefix[i] + Double(env[i]) }
        func mean(_ a: Int, _ b: Int) -> Double? {
            guard a >= 0, b <= env.count, b > a else { return nil }
            return (prefix[b] - prefix[a]) / Double(b - a)
        }
        let w = 12 // 240 ms windows
        let usable = cues.filter { $0.end - $0.start > 0.4 && $0.end - $0.start < 12 && !$0.text.contains("♬") }
        let steps = Int(range / frame)
        var scores: [Double] = []
        for step in -steps...steps {
            let d = Double(step) * frame
            var s = 0.0
            for c in usable {
                let k = Int(((c.start + d) / frame).rounded())
                if let after = mean(k, k + w), let before = mean(k - w, k) { s += after - before }
                let e = Int(((c.end + d) / frame).rounded())
                if let before = mean(e - w, e), let after = mean(e, e + w) { s += 0.5 * (before - after) }
            }
            scores.append(s / Double(usable.count))
        }
        return pick(scores, range: range, method: "audio")
    }

    /// Finds the offset that best lines up cue starts of `track` with those of `reference`.
    static func alignToTrack(_ track: [Cue], reference: [Cue], range: Double = 6) -> Estimate? {
        let ref = reference.map(\.start).sorted()
        guard ref.count > 20, track.count > 20 else { return nil }
        let starts = track.map(\.start)
        let steps = Int(range / frame)
        var scores: [Double] = []
        for step in -steps...steps {
            let d = Double(step) * frame
            var s = 0.0
            for t in starts {
                let x = t + d
                var lo = 0, hi = ref.count
                while lo < hi { let m = (lo + hi) / 2; if ref[m] < x { lo = m + 1 } else { hi = m } }
                var best = 9.0
                if lo < ref.count { best = min(best, abs(ref[lo] - x)) }
                if lo > 0 { best = min(best, abs(ref[lo - 1] - x)) }
                s += max(0, 1 - best / 0.3)
            }
            scores.append(s / Double(starts.count))
        }
        return pick(scores, range: range, method: "subtitles")
    }

    /// Chooses the peak and measures how far it stands above the typical score.
    private static func pick(_ scores: [Double], range: Double, method: String) -> Estimate? {
        guard let maxIdx = scores.indices.max(by: { scores[$0] < scores[$1] }) else { return nil }
        // Smooth a little around the peak (parabolic refinement isn't needed at 20 ms).
        let sorted = scores.sorted()
        let median = sorted[sorted.count / 2]
        let mad = sorted.map { abs($0 - median) }.sorted()[sorted.count / 2] + 1e-9
        // Best score outside ±0.3 s of the peak: a clear single peak is what we trust.
        let guardBand = Int(0.3 / frame)
        let runnerUp = scores.indices.filter { abs($0 - maxIdx) > guardBand }.map { scores[$0] }.max() ?? median
        let z = (scores[maxIdx] - median) / (1.4826 * mad)
        let margin = (scores[maxIdx] - runnerUp) / max(1e-9, scores[maxIdx] - median)
        let offset = Double(maxIdx - (scores.count - 1) / 2) * frame
        // Peaks at the very edge of the search range are not trustworthy.
        let edge = abs(offset) > range - 0.1
        let confidence = edge ? 0 : min(1, max(0, margin) * min(1, z / 8))
        return Estimate(offset: offset, confidence: confidence, method: method)
    }

    struct Decision { var offsetMs: Int?; var note: String; var log: String }

    /// Combines the audio and English-subtitle estimates into one decision.
    /// English fansub cues start a little before speech; that lead is measured
    /// from the English track and reproduced for Japanese.
    static func decideLearningOffset(learn: [Cue], support: [Cue]?, envelope: [Float]) -> Decision {
        let learnAudio = alignToAudio(learn, envelope: envelope)
        let supportAudio = support.flatMap { alignToAudio($0, envelope: envelope) }
        let learnSupport = support.flatMap { alignToTrack(learn, reference: $0) }
        let lead = (supportAudio?.confidence ?? 0) >= 0.5 ? supportAudio!.offset : 0.22
        let fromAudio = learnAudio.map { $0.offset - lead }
        let log = "jaAudio=\(learnAudio.map(\.description) ?? "-") enAudio=\(supportAudio.map(\.description) ?? "-") jaEn=\(learnSupport.map(\.description) ?? "-")"
        var value: Double?
        var how = ""
        if let a = fromAudio, let b = learnSupport?.offset, abs(a - b) <= 0.25 {
            value = (a + b) / 2; how = "audio and \(Languages.supportName) subtitles agree"
        } else if let b = learnSupport, b.confidence >= 0.45 {
            value = b.offset; how = "matched to \(Languages.supportName) subtitles"
        } else if let a = learnAudio, let f = fromAudio, a.confidence >= 0.45 {
            value = f; how = "matched to the speech"
        }
        guard let v = value else { return Decision(offsetMs: nil, note: "Couldn't detect the \(Languages.learnName) timing reliably; adjust with [ and ]", log: log) }
        var ms = Int((v * 10).rounded()) * 100   // round to 0.1 s
        if abs(ms) < 300 { ms = 0 }
        let note = ms == 0 ? "\(Languages.learnName) timing looks right (\(how))"
            : String(format: "%@ auto-aligned %@%.1f s (%@)", Languages.learnName, ms < 0 ? "−" : "+", abs(Double(ms)) / 1000, how)
        return Decision(offsetMs: ms, note: note, log: log)
    }
}
