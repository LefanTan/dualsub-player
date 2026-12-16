import AVFoundation
import CVoicevox
import Foundation

/// Natural Japanese text-to-speech with VOICEVOX CORE, downloaded once (only after the user agrees)
/// into ~/Library/Application Support/DualSubPlayer/voicevox and run in-process.
@MainActor
final class Voicevox: ObservableObject {
    static let shared = Voicevox()

    struct Voice: Identifiable, Hashable, Sendable {
        var id: UInt32 { style }
        var name: String
        var style: UInt32
        var model: String       // .vvm file name
        var credit: String
        var note: String
    }

    nonisolated static let voices: [Voice] = [
        Voice(name: "No.7 (announcer, female)", style: 30, model: "6.vvm", credit: "VOICEVOX:No.7",
              note: "Non-commercial use with credit."),
        Voice(name: "玄野武宏 Kurono Takehiro (male)", style: 11, model: "4.vvm", credit: "VOICEVOX:玄野武宏",
              note: "Free to use with credit."),
    ]

    static let coreVersion = "0.17.1"
    static let ortVersion = "1.23.2"
    static let downloads: [(name: String, url: String, size: Int64)] = [
        ("VOICEVOX CORE \(coreVersion)", "https://github.com/VOICEVOX/voicevox_core/releases/download/\(coreVersion)/voicevox_core-osx-arm64-\(coreVersion).zip", 1_188_914),
        ("ONNX Runtime \(ortVersion)", "https://github.com/VOICEVOX/onnxruntime-builder/releases/download/voicevox_onnxruntime-\(ortVersion)/voicevox_onnxruntime-osx-arm64-\(ortVersion).tgz", 5_697_683),
        ("Open JTalk dictionary", "https://github.com/r9y9/open_jtalk/releases/download/v1.11.1/open_jtalk_dic_utf_8-1.11.tar.gz", 23_646_843),
        ("Voice model 6.vvm (No.7)", "https://github.com/VOICEVOX/voicevox_vvm/releases/download/\(coreVersion)/6.vvm", 58_326_212),
        ("Voice model 4.vvm (玄野武宏)", "https://github.com/VOICEVOX/voicevox_vvm/releases/download/\(coreVersion)/4.vvm", 59_304_904),
    ]
    static var totalDownloadMB: Int { Int(downloads.reduce(0) { $0 + $1.size } / 1_000_000) }

    enum State: Equatable { case notInstalled, downloading(Double, String), installed, ready, failed(String) }
    @Published private(set) var state: State = .notInstalled
    @Published var voiceStyle: UInt32 = UInt32(UserDefaults.standard.integer(forKey: "voicevoxStyle")).nonZero ?? 30 {
        didSet { UserDefaults.standard.set(Int(voiceStyle), forKey: "voicevoxStyle") }
    }
    var voice: Voice { Self.voices.first { $0.style == voiceStyle } ?? Self.voices[0] }

    /// "Use the natural voice" (on once downloaded; the user can switch back to Apple's voice in Settings).
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "voicevoxEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "voicevoxEnabled") }
    }
    /// The user said "not now" to the one-time download offer.
    static var declined: Bool {
        get { UserDefaults.standard.bool(forKey: "voicevoxDeclined") }
        set { UserDefaults.standard.set(newValue, forKey: "voicevoxDeclined") }
    }

    nonisolated static let dir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DualSubPlayer/voicevox", isDirectory: true)
    private let queue = DispatchQueue(label: "voicevox", qos: .userInitiated)
    private nonisolated(unsafe) var loadedModels = Set<String>()
    private var clipCache: [String: Data] = [:]
    private var downloadTask: Task<Void, Never>?

    init() { state = Self.isInstalled ? .installed : .notInstalled }

    static var isInstalled: Bool { paths() != nil }

    /// Locates the files inside the extracted downloads.
    nonisolated static func paths() -> (core: String, ort: String, dict: String, models: URL)? {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return nil }
        var core: String?, ort: String?, dict: String?
        for case let u as URL in e {
            let n = u.lastPathComponent
            if n == "libvoicevox_core.dylib" { core = u.path }
            else if n.hasPrefix("libvoicevox_onnxruntime"), n.hasSuffix(".dylib") { ort = ort ?? u.path }
            else if n == "sys.dic" { dict = u.deletingLastPathComponent().path }
        }
        let models = dir.appendingPathComponent("models")
        guard let core, let ort, let dict,
              voices.allSatisfy({ fm.fileExists(atPath: models.appendingPathComponent($0.model).path) }) else { return nil }
        return (core, ort, dict, models)
    }

    // MARK: Download (only ever started by the user)

    func download() {
        guard downloadTask == nil else { return }
        state = .downloading(0, "Starting…")
        downloadTask = Task {
            defer { downloadTask = nil }
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: Self.dir, withIntermediateDirectories: true)
                let total = Double(Self.downloads.reduce(0) { $0 + $1.size })
                var done = 0.0
                for d in Self.downloads {
                    state = .downloading(done / total, "Downloading \(d.name)…")
                    let (tmp, resp) = try await URLSession.shared.download(from: URL(string: d.url)!)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw VVError.message("\(d.name): HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
                    let name = URL(string: d.url)!.lastPathComponent
                    if name.hasSuffix(".vvm") {
                        let models = Self.dir.appendingPathComponent("models", isDirectory: true)
                        try fm.createDirectory(at: models, withIntermediateDirectories: true)
                        let dst = models.appendingPathComponent(name)
                        try? fm.removeItem(at: dst)
                        try fm.moveItem(at: tmp, to: dst)
                    } else {
                        let archive = Self.dir.appendingPathComponent(name)
                        try? fm.removeItem(at: archive)
                        try fm.moveItem(at: tmp, to: archive)
                        let args = name.hasSuffix(".zip") ? ["/usr/bin/ditto", "-x", "-k", archive.path, Self.dir.path]
                                                          : ["/usr/bin/tar", "-xzf", archive.path, "-C", Self.dir.path]
                        try Self.run(args)
                        try? fm.removeItem(at: archive)
                    }
                    done += Double(d.size)
                }
                guard Self.isInstalled else { throw VVError.message("Downloaded files are incomplete.") }
                state = .installed
                Self.enabled = true
                prepare()
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancelDownload() { downloadTask?.cancel(); downloadTask = nil; state = Self.isInstalled ? .installed : .notInstalled }

    /// Deletes the downloaded engine and voices (takes effect fully after the app restarts).
    func remove() {
        try? FileManager.default.removeItem(at: Self.dir)
        clipCache = [:]
        state = .notInstalled
        Self.enabled = false
    }

    private nonisolated static func run(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw VVError.message("\(URL(fileURLWithPath: args[0]).lastPathComponent) failed (\(p.terminationStatus))") }
    }

    enum VVError: LocalizedError { case message(String); var errorDescription: String? { if case .message(let m) = self { return m }; return nil } }

    // MARK: Synthesis

    var usable: Bool { Self.enabled && (state == .installed || state == .ready) }

    /// Loads the engine and the chosen voice in the background (first time ~1–2 s).
    func prepare() {
        guard state == .installed || state == .ready, let p = Self.paths() else { return }
        let model = p.models.appendingPathComponent(voice.model).path
        queue.async {
            var err = [CChar](repeating: 0, count: 512)
            var rc = vv_init(p.core, p.ort, p.dict, &err, err.count)
            if rc == 0, !self.loadedModels.contains(model) {
                rc = vv_load_model(model, &err, err.count)
                if rc == 0 { self.loadedModels.insert(model) }
            }
            let msg = String(cString: err)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.state = rc == 0 ? .ready : .failed(msg) }
            }
        }
    }

    /// Synthesizes `text` (cached per voice and speed). Calls back on the main thread with WAV data or an error.
    func synthesize(_ text: String, slow: Bool, completion: @escaping (Result<Data, Error>) -> Void) {
        guard let p = Self.paths() else { completion(.failure(VVError.message("VOICEVOX is not installed"))); return }
        let style = voiceStyle
        let key = "\(style)|\(slow)|\(text)"
        if let d = clipCache[key] { completion(.success(d)); return }
        let model = p.models.appendingPathComponent(voice.model).path
        queue.async {
            var err = [CChar](repeating: 0, count: 512)
            func done(_ r: Result<Data, Error>) { DispatchQueue.main.async { MainActor.assumeIsolated {
                if case .success(let d) = r { self.clipCache[key] = d; if self.clipCache.count > 300 { self.clipCache.removeAll() }; self.state = .ready }
                else if case .failure(let e) = r { self.state = .failed(e.localizedDescription) }
                completion(r)
            } } }
            guard vv_init(p.core, p.ort, p.dict, &err, err.count) == 0 else { return done(.failure(VVError.message(String(cString: err)))) }
            if !self.loadedModels.contains(model) {
                guard vv_load_model(model, &err, err.count) == 0 else { return done(.failure(VVError.message(String(cString: err)))) }
                self.loadedModels.insert(model)
            }
            var json: UnsafeMutablePointer<CChar>?
            guard vv_audio_query(text, style, &json, &err, err.count) == 0, let json else { return done(.failure(VVError.message(String(cString: err)))) }
            var query = String(cString: json)
            vv_free_json(json)
            if var obj = (try? JSONSerialization.jsonObject(with: Data(query.utf8))) as? [String: Any] {
                obj["speedScale"] = slow ? 0.75 : 1.0
                obj["prePhonemeLength"] = 0.05
                obj["postPhonemeLength"] = 0.1
                if let d = try? JSONSerialization.data(withJSONObject: obj) { query = String(decoding: d, as: UTF8.self) }
            }
            var wav: UnsafeMutablePointer<UInt8>?
            var len = 0
            guard vv_synthesis(query, style, &wav, &len, &err, err.count) == 0, let wav else { return done(.failure(VVError.message(String(cString: err)))) }
            let data = Data(bytes: wav, count: len)
            vv_free_wav(wav)
            done(.success(data))
        }
    }
}

private extension UInt32 { var nonZero: UInt32? { self == 0 ? nil : self } }
