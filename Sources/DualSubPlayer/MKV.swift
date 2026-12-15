import Foundation

/// A minimal Matroska (MKV/WebM) demuxer: parses the track list and builds an
/// index of every frame (offset/size/timestamp) without copying the payload.
/// The file is memory-mapped, so parsing a 150 MB episode takes well under a second.
struct MKVTrack {
    var number = 0
    var type = 0                // 1 video, 2 audio, 17 subtitle
    var codecID = ""
    var codecPrivate: Data?
    var language = "und"
    var name = ""
    var isDefault = true
    var width = 0, height = 0
    var sampleRate: Double = 8000
    var outputSampleRate: Double = 0
    var channels = 1
    var defaultDuration: Int64 = 0      // ns
    var headerStrip: Data?              // ContentCompAlgo 3 (header stripping)
    var unsupportedCompression = false  // zlib/bzlib/lzo

    var isVideo: Bool { type == 1 }
    var isAudio: Bool { type == 2 }
    var isSubtitle: Bool { type == 17 }
}

struct MKVFrame {
    var track: Int
    var offset: Int
    var size: Int
    var pts: Int64        // ns
    var duration: Int64   // ns, 0 if unknown
    var key: Bool
}

enum MKVError: LocalizedError {
    case notMatroska, truncated, unsupported(String)
    var errorDescription: String? {
        switch self {
        case .notMatroska: return "Not a Matroska file"
        case .truncated: return "The Matroska file is truncated or damaged"
        case .unsupported(let s): return "Unsupported: \(s)"
        }
    }
}

final class MKVFile {
    let url: URL
    let data: Data
    private(set) var timecodeScale: Int64 = 1_000_000
    private(set) var durationSeconds: Double = 0
    private(set) var tracks: [MKVTrack] = []
    private(set) var frames: [MKVFrame] = []

    /// - Parameter indexFrames: when false, only the header (tracks) is parsed.
    init(url: URL, indexFrames: Bool = true, onlyTracks: Set<Int>? = nil) throws {
        self.url = url
        self.data = try Data(contentsOf: url, options: .alwaysMapped)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { throw MKVError.truncated }
            var parser = Parser(p: base, count: raw.count, indexFrames: indexFrames, onlyTracks: onlyTracks)
            try parser.run()
            timecodeScale = parser.timecodeScale
            durationSeconds = parser.duration * Double(parser.timecodeScale) / 1e9
            tracks = parser.tracks
            frames = parser.frames
        }
    }

    func track(_ number: Int) -> MKVTrack? { tracks.first { $0.number == number } }

    /// Returns the frame payload (with header-stripping bytes restored).
    func payload(_ f: MKVFrame) -> Data {
        let body = data.subdata(in: f.offset ..< f.offset + f.size)
        if let strip = track(f.track)?.headerStrip, !strip.isEmpty { return strip + body }
        return body
    }

    // MARK: - EBML parser

    private struct Parser {
        let p: UnsafePointer<UInt8>
        let count: Int
        let indexFrames: Bool
        let onlyTracks: Set<Int>?
        var timecodeScale: Int64 = 1_000_000
        var duration: Double = 0
        var tracks: [MKVTrack] = []
        var frames: [MKVFrame] = []

        static let level1: Set<UInt64> = [0x1F43B675, 0x1C53BB6B, 0x1254C367, 0x1941A469,
                                           0x1043A770, 0x114D9B74, 0x1549A966, 0x1654AE6B, 0x18538067]

        init(p: UnsafePointer<UInt8>, count: Int, indexFrames: Bool, onlyTracks: Set<Int>?) {
            self.p = p; self.count = count; self.indexFrames = indexFrames; self.onlyTracks = onlyTracks
            frames.reserveCapacity(indexFrames ? 80_000 : 0)
        }

        func vint(_ pos: inout Int, _ end: Int, marker: Bool) -> (UInt64, Bool)? {
            guard pos < end else { return nil }
            let first = p[pos]
            guard first != 0 else { return nil }
            var len = 1
            var mask: UInt8 = 0x80
            while first & mask == 0 { mask >>= 1; len += 1 }
            guard pos + len <= end else { return nil }
            var v: UInt64 = marker ? UInt64(first) : UInt64(first & (mask &- 1))
            var allOnes = (first & (mask &- 1)) == (mask &- 1)
            for i in 1..<len {
                v = (v << 8) | UInt64(p[pos + i])
                if p[pos + i] != 0xFF { allOnes = false }
            }
            pos += len
            return (v, allOnes && !marker)
        }

        /// Reads an element header. Returns (id, dataStart, dataEnd, unknownSize).
        func header(_ pos: inout Int, _ end: Int) -> (UInt64, Int, Int, Bool)? {
            guard let (id, _) = vint(&pos, end, marker: true),
                  let (size, unknown) = vint(&pos, end, marker: false) else { return nil }
            let dataStart = pos
            if unknown { return (id, dataStart, end, true) }
            let dataEnd = dataStart + Int(clamping: size)
            return (id, dataStart, min(dataEnd, end), false)
        }

        func uint(_ s: Int, _ e: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in s..<e { v = (v << 8) | UInt64(p[i]) }
            return v
        }

        func float(_ s: Int, _ e: Int) -> Double {
            let bits = uint(s, e)
            if e - s == 4 { return Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits))) }
            if e - s == 8 { return Double(bitPattern: bits) }
            return 0
        }

        func string(_ s: Int, _ e: Int) -> String {
            var end = e
            while end > s && p[end - 1] == 0 { end -= 1 }
            return String(decoding: UnsafeBufferPointer(start: p + s, count: end - s), as: UTF8.self)
        }

        func bytes(_ s: Int, _ e: Int) -> Data { Data(bytes: p + s, count: e - s) }

        mutating func run() throws {
            var pos = 0
            guard let (id, _, ebmlEnd, _) = header(&pos, count), id == 0x1A45DFA3 else { throw MKVError.notMatroska }
            pos = ebmlEnd
            // Find the Segment.
            while pos < count {
                guard let (id, s, e, _) = header(&pos, count) else { throw MKVError.truncated }
                if id == 0x18538067 { try segment(s, e); return }
                pos = e
            }
            throw MKVError.notMatroska
        }

        mutating func segment(_ start: Int, _ end: Int) throws {
            var pos = start
            while pos < end {
                guard let (id, s, e, unknown) = header(&pos, end) else { break }
                switch id {
                case 0x1549A966: info(s, e); pos = e
                case 0x1654AE6B: trackList(s, e); pos = e
                case 0x1F43B675:
                    if !indexFrames && !tracks.isEmpty { return }
                    pos = cluster(s, e, unknownSize: unknown)
                default:
                    if unknown { return }
                    pos = e
                }
            }
        }

        mutating func info(_ start: Int, _ end: Int) {
            var pos = start
            while pos < end, let (id, s, e, _) = header(&pos, end) {
                if id == 0x2AD7B1 { timecodeScale = Int64(uint(s, e)) }
                if id == 0x4489 { duration = float(s, e) }
                pos = e
            }
        }

        mutating func trackList(_ start: Int, _ end: Int) {
            var pos = start
            while pos < end, let (id, s, e, _) = header(&pos, end) {
                if id == 0xAE { tracks.append(trackEntry(s, e)) }
                pos = e
            }
        }

        func trackEntry(_ start: Int, _ end: Int) -> MKVTrack {
            var t = MKVTrack()
            var pos = start
            var ietf: String?
            while pos < end, let (id, s, e, _) = header(&pos, end) {
                switch id {
                case 0xD7: t.number = Int(uint(s, e))
                case 0x83: t.type = Int(uint(s, e))
                case 0x86: t.codecID = string(s, e)
                case 0x63A2: t.codecPrivate = bytes(s, e)
                case 0x22B59C: t.language = string(s, e)
                case 0x22B59D: ietf = string(s, e)
                case 0x536E: t.name = string(s, e)
                case 0x88: t.isDefault = uint(s, e) != 0
                case 0x23E383: t.defaultDuration = Int64(uint(s, e))
                case 0xE0:
                    var q = s
                    while q < e, let (cid, cs, ce, _) = header(&q, e) {
                        if cid == 0xB0 { t.width = Int(uint(cs, ce)) }
                        if cid == 0xBA { t.height = Int(uint(cs, ce)) }
                        q = ce
                    }
                case 0xE1:
                    var q = s
                    while q < e, let (cid, cs, ce, _) = header(&q, e) {
                        if cid == 0xB5 { t.sampleRate = float(cs, ce) }
                        if cid == 0x78B5 { t.outputSampleRate = float(cs, ce) }
                        if cid == 0x9F { t.channels = Int(uint(cs, ce)) }
                        q = ce
                    }
                case 0x6D80: contentEncodings(s, e, &t)
                default: break
                }
                pos = e
            }
            if let ietf, !ietf.isEmpty, t.language == "und" { t.language = ietf }
            return t
        }

        func contentEncodings(_ start: Int, _ end: Int, _ t: inout MKVTrack) {
            var pos = start
            while pos < end, let (id, s, e, _) = header(&pos, end) {
                if id == 0x6240 {
                    var q = s
                    while q < e, let (cid, cs, ce, _) = header(&q, e) {
                        if cid == 0x5034 { // ContentCompression
                            var algo: UInt64 = 0
                            var settings: Data?
                            var r = cs
                            while r < ce, let (did, ds, de, _) = header(&r, ce) {
                                if did == 0x4254 { algo = uint(ds, de) }
                                if did == 0x4255 { settings = bytes(ds, de) }
                                r = de
                            }
                            if algo == 3 { t.headerStrip = settings } else { t.unsupportedCompression = true }
                        }
                        q = ce
                    }
                }
                pos = e
            }
        }

        /// Parses one cluster and returns the position after it.
        mutating func cluster(_ start: Int, _ end: Int, unknownSize: Bool) -> Int {
            var pos = start
            var clusterTime: Int64 = 0
            while pos < end {
                let elementStart = pos
                guard let (id, s, e, unknown) = header(&pos, end) else { return end }
                if unknownSize && Parser.level1.contains(id) { return elementStart }
                switch id {
                case 0xE7: clusterTime = Int64(uint(s, e))
                case 0xA3: block(s, e, clusterTime: clusterTime, simple: true, duration: nil, hasRef: false)
                case 0xA0:
                    var q = s
                    var blockRange: (Int, Int)?
                    var dur: Int64?
                    var hasRef = false
                    while q < e, let (cid, cs, ce, _) = header(&q, e) {
                        if cid == 0xA1 { blockRange = (cs, ce) }
                        if cid == 0x9B { dur = Int64(uint(cs, ce)) }
                        if cid == 0xFB { hasRef = true }
                        q = ce
                    }
                    if let (bs, be) = blockRange {
                        block(bs, be, clusterTime: clusterTime, simple: false, duration: dur, hasRef: hasRef)
                    }
                default:
                    if unknown { return end }
                }
                pos = e
            }
            return end
        }

        mutating func block(_ start: Int, _ end: Int, clusterTime: Int64, simple: Bool, duration: Int64?, hasRef: Bool) {
            guard indexFrames else { return }
            var pos = start
            guard let (trackNo, _) = vint(&pos, end, marker: false), pos + 3 <= end else { return }
            let track = Int(trackNo)
            if let only = onlyTracks, !only.contains(track) { return }
            let rel = Int16(bitPattern: UInt16(p[pos]) << 8 | UInt16(p[pos + 1]))
            let flags = p[pos + 2]
            pos += 3
            let key = simple ? (flags & 0x80) != 0 : !hasRef
            let scale = timecodeScale
            let pts = (clusterTime + Int64(rel)) * scale
            let blockDuration = (duration ?? 0) * scale
            let lacing = (flags >> 1) & 3
            if lacing == 0 {
                frames.append(MKVFrame(track: track, offset: pos, size: end - pos, pts: pts, duration: blockDuration, key: key))
                return
            }
            guard pos < end else { return }
            let n = Int(p[pos]) + 1
            pos += 1
            var sizes: [Int] = []
            switch lacing {
            case 1: // Xiph
                for _ in 0..<(n - 1) {
                    var size = 0
                    while pos < end {
                        let b = Int(p[pos]); pos += 1
                        size += b
                        if b != 255 { break }
                    }
                    sizes.append(size)
                }
            case 3: // EBML
                guard let (first, _) = vint(&pos, end, marker: false) else { return }
                var size = Int(first)
                sizes.append(size)
                for _ in 1..<max(1, n - 1) where n > 2 {
                    let before = pos
                    guard let (raw, _) = vint(&pos, end, marker: false) else { return }
                    let len = pos - before
                    let bias = (Int64(1) << (7 * len - 1)) - 1
                    size += Int(Int64(raw) - bias)
                    sizes.append(size)
                }
            default: // fixed
                let each = (end - pos) / n
                sizes = Array(repeating: each, count: n - 1)
            }
            let used = sizes.reduce(0, +)
            sizes.append(end - pos - used)
            let t = tracks.first { $0.number == track }
            var frameDur = t?.defaultDuration ?? 0
            if frameDur == 0, let t, t.codecID.hasPrefix("A_AAC") { frameDur = Int64(1024.0 / t.sampleRate * 1e9) }
            for (i, size) in sizes.enumerated() where size > 0 && pos + size <= end {
                frames.append(MKVFrame(track: track, offset: pos, size: size, pts: pts + Int64(i) * frameDur,
                                       duration: frameDur, key: key))
                pos += size
            }
        }
    }
}
