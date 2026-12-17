import AVFoundation
import CoreMedia
import CryptoKit
import Foundation

/// Turns an MKV into an MP4 that AVPlayer can play, by copying the compressed
/// H.264/HEVC video and AAC/AC-3 audio packets (no re-encoding) with AVAssetWriter.
/// Results are cached in ~/Library/Caches/DualSubPlayer/remux.
enum Remuxer {
    static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DualSubPlayer/remux", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let nativeExtensions: Set<String> = ["mp4", "m4v", "mov"]

    static func cacheURL(for src: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: src.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(src.path)|\(size)|\(Int(mtime))|v2"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(hash + ".mp4")
    }

    /// Returns a URL AVPlayer can open: the file itself, a cached remux, or a fresh remux.
    static func playableURL(for src: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if nativeExtensions.contains(src.pathExtension.lowercased()) { return src }
        let dst = cacheURL(for: src)
        if FileManager.default.fileExists(atPath: dst.path) { return dst }
        let tmp = dst.deletingPathExtension().appendingPathExtension("partial.mp4")
        try? FileManager.default.removeItem(at: tmp)
        do {
            try await remuxNative(src: src, dst: tmp, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            guard let ffmpeg = findFFmpeg() else { throw error }
            NSLog("DualSub: native remux failed (\(error)); falling back to \(ffmpeg)")
            try await remuxFFmpeg(ffmpeg, src: src, dst: tmp)
        }
        try FileManager.default.moveItem(at: tmp, to: dst)
        return dst
    }

    static func findFFmpeg() -> String? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func remuxFFmpeg(_ ffmpeg: String, src: URL, dst: URL) async throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-nostdin", "-y", "-v", "error", "-i", src.path, "-map", "0:v:0", "-map", "0:a:0?",
                       "-c:v", "copy", "-tag:v", "avc1", "-c:a", "aac", "-b:a", "192k", "-sn", "-dn", dst.path]
        try p.run()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            p.terminationHandler = { _ in c.resume() }
        }
        if p.terminationStatus != 0 {
            // Retry letting ffmpeg choose the video tag (e.g. HEVC)
            p.arguments = nil
            let q = Process()
            q.executableURL = URL(fileURLWithPath: ffmpeg)
            q.arguments = ["-nostdin", "-y", "-v", "error", "-i", src.path, "-map", "0:v:0", "-map", "0:a:0?",
                           "-c:v", "copy", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "192k", "-sn", "-dn", dst.path]
            try q.run()
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                q.terminationHandler = { _ in c.resume() }
            }
            if q.terminationStatus != 0 { throw MKVError.unsupported("ffmpeg could not convert this file") }
        }
    }

    // MARK: - Native remux

    private static func videoFormat(_ t: MKVTrack) throws -> CMFormatDescription {
        let codec: CMVideoCodecType
        let atom: String
        switch t.codecID {
        case "V_MPEG4/ISO/AVC": codec = kCMVideoCodecType_H264; atom = "avcC"
        case "V_MPEGH/ISO/HEVC": codec = kCMVideoCodecType_HEVC; atom = "hvcC"
        default: throw MKVError.unsupported("video codec \(t.codecID)")
        }
        guard let priv = t.codecPrivate else { throw MKVError.unsupported("missing \(atom)") }
        let ext: [CFString: Any] = [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: [atom: priv]]
        var fd: CMFormatDescription?
        let st = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: codec,
                                                width: Int32(t.width), height: Int32(t.height),
                                                extensions: ext as CFDictionary, formatDescriptionOut: &fd)
        guard st == noErr, let fd else { throw MKVError.unsupported("video format (\(st))") }
        return fd
    }

    private static let aacRates: [Double] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    private static func audioSpecificConfig(_ t: MKVTrack) -> Data {
        if let p = t.codecPrivate, p.count >= 2 { return p }
        var aot = 2
        if t.codecID.contains("MAIN") { aot = 1 } else if t.codecID.contains("SSR") { aot = 3 } else if t.codecID.contains("SBR") { aot = 5 }
        let idx = aacRates.firstIndex(of: t.sampleRate) ?? 3
        let v = (aot << 11) | (idx << 7) | (min(t.channels, 7) << 3)
        return Data([UInt8(v >> 8), UInt8(v & 0xFF)])
    }

    /// Wraps an AudioSpecificConfig in an MPEG-4 ES descriptor (the "esds" magic cookie).
    private static func esdsCookie(_ asc: Data) -> Data {
        func desc(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
            var n = body.count
            var len: [UInt8] = [UInt8(n & 0x7F)]
            n >>= 7
            while n > 0 { len.insert(UInt8(n & 0x7F) | 0x80, at: 0); n >>= 7 }
            return [tag] + len + body
        }
        let dsi = desc(0x05, [UInt8](asc))
        let dcd = desc(0x04, [0x40, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] + dsi)
        let sl = desc(0x06, [0x02])
        return Data(desc(0x03, [0, 0, 0] + dcd + sl))
    }

    private static func audioFormat(_ t: MKVTrack) throws -> (CMFormatDescription, Int64) {
        var asbd = AudioStreamBasicDescription()
        asbd.mChannelsPerFrame = UInt32(max(1, t.channels))
        var cookie: Data?
        var frameDur: Int64
        if t.codecID.hasPrefix("A_AAC") {
            let asc = audioSpecificConfig(t)
            asbd.mFormatID = kAudioFormatMPEG4AAC
            asbd.mFramesPerPacket = 1024
            // Core (non-SBR) sample rate from the ASC when present.
            let b = [UInt8](asc)
            let idx = b.count >= 2 ? Int(((b[0] & 0x07) << 1) | (b[1] >> 7)) : 3
            asbd.mSampleRate = idx < aacRates.count ? aacRates[idx] : t.sampleRate
            cookie = esdsCookie(asc)
            frameDur = Int64(1024.0 / asbd.mSampleRate * 1e9)
        } else if t.codecID == "A_AC3" || t.codecID == "A_EAC3" {
            asbd.mFormatID = t.codecID == "A_AC3" ? kAudioFormatAC3 : kAudioFormatEnhancedAC3
            asbd.mFramesPerPacket = 1536
            asbd.mSampleRate = t.sampleRate
            frameDur = Int64(1536.0 / t.sampleRate * 1e9)
        } else {
            throw MKVError.unsupported("audio codec \(t.codecID)")
        }
        var fd: CMAudioFormatDescription?
        let st: OSStatus
        if let cookie {
            st = cookie.withUnsafeBytes { buf in
                CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                               magicCookieSize: cookie.count, magicCookie: buf.baseAddress,
                                               extensions: nil, formatDescriptionOut: &fd)
            }
        } else {
            st = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                                magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fd)
        }
        guard st == noErr, let fd else { throw MKVError.unsupported("audio format (\(st))") }
        return (fd, frameDur)
    }

    private struct Sample { var offset: Int; var size: Int; var pts: Int64; var dts: Int64; var dur: Int64; var key: Bool }

    static func remuxNative(src: URL, dst: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let mkv = try MKVFile(url: src)
        guard let vt = mkv.tracks.first(where: { $0.isVideo }) else { throw MKVError.unsupported("no video track") }
        let audios = mkv.tracks.filter { $0.isAudio }
        let at = audios.first { Languages.code(forExactTag: $0.language) == Languages.learning } ?? audios.first { $0.isDefault } ?? audios.first
        if vt.unsupportedCompression || (at?.unsupportedCompression ?? false) { throw MKVError.unsupported("compressed tracks") }
        let vfd = try videoFormat(vt)
        let afmt = try at.map(audioFormat)

        // Build per-track sample lists.
        var vs: [Sample] = []
        var aus: [Sample] = []
        for f in mkv.frames {
            if f.track == vt.number { vs.append(Sample(offset: f.offset, size: f.size, pts: f.pts, dts: 0, dur: f.duration, key: f.key)) }
            else if let at, f.track == at.number { aus.append(Sample(offset: f.offset, size: f.size, pts: f.pts, dts: 0, dur: f.duration, key: true)) }
        }
        guard !vs.isEmpty else { throw MKVError.unsupported("empty video track") }
        // MKV stores presentation times only; synthesize monotonic decode times.
        let sorted = vs.map(\.pts).sorted()
        var shift: Int64 = 0
        for i in vs.indices { shift = max(shift, sorted[i] - vs[i].pts) }
        let defaultVDur = vt.defaultDuration > 0 ? vt.defaultDuration : (sorted.count > 1 ? (sorted.last! - sorted.first!) / Int64(sorted.count - 1) : 41_708_333)
        for i in vs.indices {
            vs[i].dts = sorted[i] - shift + shift   // = sorted[i]; pts shifted below
            vs[i].pts += shift
            vs[i].dur = i + 1 < sorted.count ? sorted[i + 1] - sorted[i] : defaultVDur
        }
        if let afmt {
            for i in aus.indices {
                aus[i].pts += shift
                aus[i].dts = aus[i].pts
                aus[i].dur = afmt.1
            }
        }
        let startTime = (vs.map(\.pts).min() ?? 0)

        let writer = try AVAssetWriter(outputURL: dst, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = false
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: vfd)
        vin.expectsMediaDataInRealTime = false
        vin.mediaTimeScale = 90000
        writer.add(vin)
        var ain: AVAssetWriterInput?
        if let afmt {
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: afmt.0)
            i.expectsMediaDataInRealTime = false
            if let at, at.language != "und" { i.languageCode = at.language }
            writer.add(i)
            ain = i
        }
        guard writer.startWriting() else { throw writer.error ?? MKVError.unsupported("cannot write MP4") }
        writer.startSession(atSourceTime: CMTime(value: startTime, timescale: 1_000_000_000))

        let strip: [Int: Data] = Dictionary(uniqueKeysWithValues: mkv.tracks.compactMap { t in t.headerStrip.map { (t.number, $0) } })
        let data = mkv.data
        let total = Double(vs.count)

        func makeBuffer(_ s: Sample, fd: CMFormatDescription, strip: Data?, audio: Bool) -> CMSampleBuffer? {
            let prefix = strip ?? Data()
            let len = prefix.count + s.size
            var bb: CMBlockBuffer?
            guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: len,
                                                     blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                     dataLength: len, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                     blockBufferOut: &bb) == noErr, let bb else { return nil }
            if !prefix.isEmpty {
                _ = prefix.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: prefix.count) }
            }
            _ = data.withUnsafeBytes { raw in
                CMBlockBufferReplaceDataBytes(with: raw.baseAddress! + s.offset, blockBuffer: bb, offsetIntoDestination: prefix.count, dataLength: s.size)
            }
            var sb: CMSampleBuffer?
            let pts = CMTime(value: s.pts, timescale: 1_000_000_000)
            if audio {
                var desc = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(len))
                guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: bb,
                                                                          formatDescription: fd, sampleCount: 1,
                                                                          presentationTimeStamp: pts, packetDescriptions: &desc,
                                                                          sampleBufferOut: &sb) == noErr else { return nil }
            } else {
                var timing = CMSampleTimingInfo(duration: CMTime(value: max(1, s.dur), timescale: 1_000_000_000),
                                                presentationTimeStamp: pts,
                                                decodeTimeStamp: CMTime(value: s.dts, timescale: 1_000_000_000))
                var size = len
                guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: fd,
                                                sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr,
                      let sb else { return nil }
                if !s.key, let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
                   CFArrayGetCount(arr) > 0 {
                    let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
                    CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                         Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
                }
            }
            return sb
        }

        let group = DispatchGroup()
        let failed = ManagedAtomicFlag()

        func pump(_ input: AVAssetWriterInput, _ samples: [Sample], fd: CMFormatDescription, strip: Data?, audio: Bool, label: String) {
            group.enter()
            var index = 0
            let queue = DispatchQueue(label: "remux.\(label)")
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if index >= samples.count || failed.value {
                        input.markAsFinished()
                        group.leave()
                        return
                    }
                    if let sb = makeBuffer(samples[index], fd: fd, strip: strip, audio: audio) {
                        if !input.append(sb) { failed.value = true }
                    }
                    index += 1
                    if !audio && index % 500 == 0 { progress(Double(index) / total) }
                }
            }
        }
        pump(vin, vs, fd: vfd, strip: strip[vt.number], audio: false, label: "video")
        if let ain, let afmt, let at { pump(ain, aus, fd: afmt.0, strip: strip[at.number], audio: true, label: "audio") }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { c.resume() }
        }
        if failed.value || writer.status == .failed {
            writer.cancelWriting()
            throw writer.error ?? MKVError.unsupported("writing failed")
        }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? MKVError.unsupported("finishing failed") }
        progress(1)
    }
}

final class ManagedAtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}
