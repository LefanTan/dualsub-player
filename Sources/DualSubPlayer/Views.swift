import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: PlayerModel
    @AppStorage(PanelText.key) private var panelTextSize = PanelText.defaultSize
    @State private var showSettings = false
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            Playlist()
                .navigationSplitViewColumnWidth(min: 200, ideal: 280, max: 420)
        } detail: {
            PlayerArea()
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { model.copyCurrentLine() } label: { Label("Copy Line", systemImage: "doc.on.doc") }
                            .help("Copy the current subtitle line(s)")
                        Button { model.explainCurrentLine() } label: { Label("Explain", systemImage: "sparkles") }
                            .help("Explain the current \(Languages.learnName) line's grammar with AI (G)")
                        Button { model.toggleVocab() } label: { Label("Episode Prep", systemImage: "character.book.closed") }
                            .help(model.hasLearningSubs ? "Episode prep: key vocab and grammar to learn before watching (V)"
                                                        : "Episode vocab needs \(Languages.learnName) subtitles for this episode")
                            .disabled(!model.hasLearningSubs)
                        Toggle(isOn: Binding(get: { model.showLearn }, set: { model.showLearn = $0 })) { Label(Languages.learnTag, systemImage: "captions.bubble").labelStyle(.titleOnly) }
                            .help("\(Languages.learnName) subtitles (J)")
                        Toggle(isOn: Binding(get: { model.showSupport }, set: { model.showSupport = $0 })) { Label(Languages.supportTag, systemImage: "captions.bubble").labelStyle(.titleOnly) }
                            .help("\(Languages.supportName) subtitles (E)")
                        Button { showSettings.toggle() } label: { Label("Subtitle Settings", systemImage: "captions.bubble") }
                            .help("Subtitle settings: sources, timing, size, lookup")
                            .popover(isPresented: $showSettings, arrowEdge: .bottom) { SettingsPopover().environmentObject(model) }
                        Button { model.showShortcuts.toggle() } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
                            .help("Keyboard shortcuts (?)")
                            .popover(isPresented: $model.showShortcuts, arrowEdge: .bottom) { ShortcutsView() }
                        SettingsLink { Label("Settings", systemImage: "gearshape") }
                            .help("Settings: languages, subtitles, AI, voice, known words (⌘,)")
                    }
                }
                .navigationTitle(model.current?.name ?? "DualSub Player")
                .inspector(isPresented: Binding(get: { model.explainState != nil || model.vocabState != nil },
                                                set: { if !$0 { model.closeExplain(); model.closeVocab() } })) {
                    Group {
                        if model.vocabState != nil { VocabPanel() } else { ExplainPanel() }
                    }
                    .environmentObject(model)
                    .font(.system(size: PanelText.pt(13)))
                    .id(panelTextSize)   // re-render every panel view when the text size changes
                    .inspectorColumnWidth(min: 340, ideal: 480, max: 760)
                }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.open(url: url) } }
                }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 4).padding(4).allowsHitTesting(false)
            }
        }
        .onAppear { model.restoreLastFolder() }
    }
}

struct Playlist: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        Group {
            if model.videos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "folder.badge.plus").font(.system(size: 36)).foregroundStyle(.secondary)
                    Text("Open a folder of videos").foregroundStyle(.secondary)
                    Button("Open Folder…") { model.openFolderPanel() }.help("Choose a folder of videos (⌘O)")
                    Text("or drop a folder here").font(.caption).foregroundStyle(.tertiary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding(get: { model.current?.id }, set: { id in
                    if let id, id != model.current?.id, let v = model.videos.first(where: { $0.id == id }) { model.play(v) }
                })) {
                    Section(model.folder?.lastPathComponent ?? "Videos") {
                        ForEach(model.videos) { v in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.name).lineLimit(2).font(.callout)
                                HStack(spacing: 4) {
                                    Badge(text: Languages.learnTag, on: v.hasLearn)
                                    Badge(text: Languages.supportTag, on: v.hasSupport)
                                    if let p = progressFraction(v) {
                                        ProgressView(value: p).frame(width: 60).controlSize(.mini)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                            .tag(v.id)
                        }
                    }
                }
            }
        }
    }

    func progressFraction(_ v: VideoItem) -> Double? {
        guard let pos = UserDefaults.standard.dictionary(forKey: "positions")?[v.url.path] as? Double, pos > 5 else { return nil }
        return min(1, pos / 1420)
    }
}

struct Badge: View {
    var text: String
    var on: Bool
    var body: some View {
        Text(text).font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(on ? Color.accentColor.opacity(0.8) : Color.gray.opacity(0.25)))
            .foregroundStyle(on ? .white : .secondary)
    }
}

struct PlayerArea: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        ZStack {
            Color.black
            PlayerViewRep(player: model.player)
            SubtitleOverlay()
            if let status = model.status {
                VStack(spacing: 8) {
                    Text(status).foregroundStyle(.white)
                    if let p = model.progress { ProgressView(value: p).frame(width: 240) } else { ProgressView().controlSize(.small) }
                    Text("Converting MKV to MP4 (no re-encoding, cached for next time)").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                .padding(16).background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.7)))
            }
            if let err = model.errorMessage {
                Text(err).foregroundStyle(.white).padding(12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.red.opacity(0.75)))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 16)
                    .onTapGesture { model.errorMessage = nil }
            }
            if let tr = model.translation {
                HStack(spacing: 10) {
                    if tr.error == nil { ProgressView(value: Double(tr.done), total: Double(max(1, tr.total))).frame(width: 140) }
                    Text(tr.error.map { "AI translation failed: \($0)" } ??
                         "AI translating \(tr.done)/\(tr.total) lines · \(tr.usage.summary)")
                        .font(.callout).foregroundStyle(.white).lineLimit(3)
                    Button(tr.error == nil ? "Cancel" : "Dismiss") { model.cancelTranslation() }
                        .help(tr.error == nil ? "Stop the AI translation" : "Hide this message")
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(tr.error == nil ? .black.opacity(0.75) : .red.opacity(0.8)))
                .frame(maxWidth: 640)
                .frame(maxHeight: .infinity, alignment: .top).padding(.top, 12)
            }
            if let s = model.languageSuggestion {
                HStack(spacing: 10) {
                    Image(systemName: "globe").foregroundStyle(.white)
                    Text("This folder's subtitles look \(Languages.info(s.learning).name). Learn \(Languages.info(s.learning).name) here, with \(Languages.info(s.support).name) as your language?")
                        .font(.callout).foregroundStyle(.white).lineLimit(2)
                    Button("Learn \(Languages.info(s.learning).name)") { model.setFolderPair(s) }
                        .help("Use \(s.label) for the videos in this folder (change it in Settings ▸ Languages)")
                    Button("Keep \(Languages.learnName)") { model.dismissLanguageSuggestion() }
                        .help("Keep learning \(Languages.learnName) in this folder and don't ask again")
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.8)))
                .frame(maxWidth: 720)
                .frame(maxHeight: .infinity, alignment: .top).padding(.top, 12)
            }
            if let t = model.toast {
                Text(t).padding(10).background(Capsule().fill(.black.opacity(0.75))).foregroundStyle(.white)
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 20)
            }
            if model.current == nil && model.status == nil {
                VStack(spacing: 6) {
                    Text("DualSub Player").font(.title).foregroundStyle(.white.opacity(0.8))
                    Text("File ▸ Open Folder… (⌘O) or drop a folder or video here").foregroundStyle(.white.opacity(0.5))
                    Text("Space play/pause · ←/→ 5s · A/D prev/next line · S replay line · J/E toggle subs · F fullscreen")
                        .font(.caption).foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}

/// AVPlayerView without its own subtitle rendering; we draw subtitles ourselves.
struct PlayerViewRep: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .inline
        v.showsFullScreenToggleButton = true
        v.allowsPictureInPicturePlayback = false
        v.videoGravity = .resizeAspect
        return v
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

// MARK: - Subtitle overlay

struct OverlayAnchors {
    var token: Anchor<CGRect>?
    var box: Anchor<CGRect>?
}

struct OverlayAnchorsKey: PreferenceKey {
    static var defaultValue = OverlayAnchors()
    static func reduce(value: inout OverlayAnchors, nextValue: () -> OverlayAnchors) {
        let n = nextValue()
        value.token = value.token ?? n.token
        value.box = value.box ?? n.box
    }
}

struct SubtitleOverlay: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 6) {
                Spacer()
                if model.showLearn, let learn = model.learnLine {
                    LearningLine(text: learn, fontSize: scaled(model.learnFontSize, geo.size))
                        .onHover { model.hoverSubtitles($0) }
                        .transformAnchorPreference(key: OverlayAnchorsKey.self, value: .bounds) { v, a in v.box = a }
                }
                if model.showSupport, let support = model.supportLine {
                    Text(support)
                        .font(.system(size: scaled(model.supportFontSize, geo.size), weight: .regular))
                        .foregroundStyle(Color(white: 0.8))
                        .multilineTextAlignment(.center)
                        .shadow(color: .black, radius: 2)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45)))
                        .textSelection(.enabled)
                        .contextMenu {
                            Button("Copy \(Languages.supportName)") { model.copyText(support, label: "\(Languages.supportName) line") }
                            if let learn = model.learnLine {
                                Button("Copy \(Languages.learnName)") { model.copyText(learn, label: "\(Languages.learnName) line") }
                                Button("Copy Both") { model.copyText(learn + "\n" + support, label: "both lines") }
                            }
                        }
                }
            }
            .padding(.bottom, 64)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .overlayPreferenceValue(OverlayAnchorsKey.self) { anchors in
            GeometryReader { geo in
                let anchor = anchors.token
                let boxTop = anchors.box.map { geo[$0].minY }
                if model.selection != nil || !model.results.isEmpty || !model.lookupQuery.isEmpty {
                    let rect = anchor.map { geo[$0] } ?? CGRect(x: geo.size.width / 2, y: geo.size.height - 120, width: 0, height: 0)
                    let width: CGFloat = 400
                    let x = min(max(rect.midX - width / 2, 8), max(8, geo.size.width - width - 8))
                    let h = max(220, (boxTop ?? rect.minY) - 6)
                    VStack(spacing: 0) {
                        Spacer(minLength: 8)
                        LookupCard().frame(width: width).fixedSize(horizontal: false, vertical: true)
                            .reportGlobalFrame { OutsideClick.cardFrame = $0 }
                            .onDisappear { OutsideClick.cardFrame = nil }
                    }
                    .frame(width: width, height: h, alignment: .bottom)
                    .position(x: x + width / 2, y: h / 2)
                }
            }
        }
    }

    func scaled(_ base: Double, _ size: CGSize) -> CGFloat {
        CGFloat(base) * max(0.6, min(2.0, size.width / 960))
    }
}

extension View {
    /// Calls `update` with this view's frame in SwiftUI global coordinates whenever it changes.
    func reportGlobalFrame(_ update: @escaping (CGRect) -> Void) -> some View {
        background(GeometryReader { g in
            let f = g.frame(in: .global)
            Color.clear.onAppear { update(f) }.onChange(of: f) { _, n in update(n) }
        })
    }
}

struct CharFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// The Japanese subtitle line, drawn one character at a time so it can be clicked by word
/// (dictionary lookup), shift-clicked to extend, or drag-selected character by character.
struct LearningLine: View {
    @EnvironmentObject var model: PlayerModel
    var text: String
    var fontSize: CGFloat
    @State private var hovered: Int?                 // global offset of the token under the mouse
    @State private var frames: [Int: CGRect] = [:]   // global char index → frame in "jaLine" space
    @State private var dragAnchor: Int?
    /// Character frames in window coordinates, for the self-test's synthetic mouse events.
    nonisolated(unsafe) static var debugFrames: [Int: CGRect] = [:]

    /// Rows of the cue with the global character offset each row starts at (rows are joined by "\n").
    private var rows: [(text: String, base: Int)] {
        var out: [(String, Int)] = []
        var base = 0
        for r in text.components(separatedBy: "\n") { out.append((r, base)); base += r.count + 1 }
        return out
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    if model.showFurigana, let r = Languages.pack.reading(of: row.text), r != row.text {
                        Text(r).font(.system(size: fontSize * 0.45)).foregroundStyle(.white.opacity(0.75))
                    }
                    rowView(row.text, base: row.base)
                }
            }
        }
        .onPreferenceChange(CharFramesKey.self) { frames = $0; LearningLine.debugFrames = $0 }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.5)))
        .reportGlobalFrame { OutsideClick.lineFrame = $0 }
        .onDisappear { OutsideClick.lineFrame = nil }
        .contentShape(Rectangle())
        // One gesture for the whole cue: click = word, double-click = exact word, triple-click = whole
        // subtitle, shift-click = extend, drag = any range (also across rows and wrapped lines).
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    let dist = hypot(v.translation.width, v.translation.height)
                    guard dist >= 4 || dragAnchor != nil, let start = charIndex(at: v.startLocation), let end = charIndex(at: v.location) else { return }
                    dragAnchor = start
                    model.selectRange(line: text, lineIndex: 0, start: min(start, end), length: abs(end - start) + 1)
                }
                .onEnded { v in
                    if dragAnchor != nil {
                        model.lookup(phrase: model.selectedText)
                        model.recordLookup()
                    } else if let i = charIndex(at: v.location, strict: true) {
                        click(at: i, count: NSApp.currentEvent?.clickCount ?? 1, shift: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift))
                    }
                    dragAnchor = nil
                }
        )
        .contextMenu {
            if model.selection != nil { Button("Copy Selection  “\(model.selectedText)”") { model.copyText(model.selectedText, label: "selection") } }
            Button("Copy \(Languages.learnName)") { model.copyText(text, label: "\(Languages.learnName) line") }
            if let support = model.supportLine { Button("Copy \(Languages.supportName)") { model.copyText(support, label: "\(Languages.supportName) line") } }
            Button("Copy Both") { model.copyText([text, model.supportLine].compactMap { $0 }.joined(separator: "\n"), label: "both lines") }
            Divider()
            Button("Select Whole Subtitle") { click(at: 0, count: 3, shift: false) }
            Button("Explain Grammar (G)") { model.explain(line: text) }
            Button("Search \(Languages.pack.webDictionary.name)") { model.openWebDictionary(model.selection != nil ? model.selectedText : text) }
        }
    }

    func click(at i: Int, count: Int, shift: Bool) {
        let chars = Array(text)
        guard i < chars.count, chars[i] != "\n" else { return }
        if count >= 3 {
            model.selectRange(line: text, lineIndex: 0, start: 0, length: chars.count)
            model.lookup(phrase: model.selectedText)
            return
        }
        guard let tok = token(at: i) else { return }
        if count == 2 {
            model.selectRange(line: text, lineIndex: 0, start: tok.start, length: tok.length)
            model.lookup(phrase: model.selectedText)
        } else {
            model.select(line: text, lineIndex: 0, start: tok.start, length: tok.length, extend: shift)
        }
        model.recordLookup()
    }

    /// The tokenizer's word containing global character `i`.
    func token(at i: Int) -> (start: Int, length: Int)? {
        for row in rows where i >= row.base && i < row.base + row.text.count {
            let local = i - row.base
            if let t = Languages.pack.tokenize(row.text).first(where: { local >= $0.offset && local < $0.offset + $0.text.count }) {
                return (row.base + t.offset, t.text.count)
            }
            return (i, 1)
        }
        return nil
    }

    /// Character-precise hit test across rows and wrapped line fragments: pick the visual line by y,
    /// then the character by x (clamped to the ends of that line).
    func charIndex(at p: CGPoint, strict: Bool = false) -> Int? {
        guard !frames.isEmpty else { return nil }
        if strict { return frames.first(where: { $0.value.insetBy(dx: 0, dy: -3).contains(p) })?.key }
        // Group characters into visual lines by their vertical centre.
        var lines: [(minY: CGFloat, maxY: CGFloat, items: [(Int, CGRect)])] = []
        for (k, f) in frames.sorted(by: { $0.key < $1.key }) {
            if let j = lines.firstIndex(where: { abs(($0.minY + $0.maxY) / 2 - f.midY) < f.height / 2 }) {
                lines[j].items.append((k, f))
            } else {
                lines.append((f.minY, f.maxY, [(k, f)]))
            }
        }
        guard let line = lines.min(by: { dy(p.y, $0.minY, $0.maxY) < dy(p.y, $1.minY, $1.maxY) }) else { return nil }
        let items = line.items.sorted { $0.1.minX < $1.1.minX }
        if let hit = items.first(where: { p.x >= $0.1.minX && p.x < $0.1.maxX }) { return hit.0 }
        return p.x < (items.first?.1.minX ?? 0) ? items.first?.0 : items.last?.0
    }

    private func dy(_ y: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { y < lo ? lo - y : (y > hi ? y - hi : 0) }

    func rowView(_ row: String, base: Int) -> some View {
        let chars = Array(row)
        let tokens = Languages.pack.tokenize(row)
        var tokenAt = [Int](repeating: 0, count: chars.count)
        for (ti, t) in tokens.enumerated() { for k in t.offset ..< min(chars.count, t.offset + t.text.count) { tokenAt[k] = ti } }
        // Wrap units: one character each, or for space-separated languages a word with its trailing spaces,
        // so a line never breaks inside a word.
        var units: [Range<Int>] = []
        if Languages.pack.spaceSeparated {
            var start = 0
            for i in chars.indices where i + 1 == chars.count || (chars[i].isWhitespace && !chars[i + 1].isWhitespace) {
                units.append(start ..< i + 1); start = i + 1
            }
        } else {
            units = chars.indices.map { $0 ..< $0 + 1 }
        }
        return FlowLayout(spacing: 0) {
            ForEach(Array(units.enumerated()), id: \.offset) { _, unit in
                HStack(spacing: 0) {
                    ForEach(Array(unit), id: \.self) { ci in
                        charView(chars[ci], gi: base + ci, token: tokens.isEmpty ? nil : tokens[tokenAt[ci]], base: base)
                            .background(GeometryReader { g in
                                Color.clear.preference(key: CharFramesKey.self, value: [base + ci: g.frame(in: .global)])
                            })
                    }
                }
            }
        }
    }

    @ViewBuilder
    func charView(_ ch: Character, gi: Int, token tok: WordToken?, base: Int) -> some View {
        let sel = model.selection.flatMap { $0.line == text ? $0 : nil }
        let isSelected = sel.map { gi >= $0.start && gi < $0.start + $0.length } ?? false
        let isFirstSelected = sel?.start == gi
        let tokStart = tok.map { base + $0.offset }
        let hover = tok.map { _ in hovered == tokStart && tok!.isWord } ?? false
        Text(String(ch))
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(isSelected ? Color.yellow : Color.white)
            .shadow(color: .black, radius: 2)
            .padding(.vertical, 2)
            .background(Rectangle().fill(isSelected ? Color.yellow.opacity(0.18) : (hover ? Color.white.opacity(0.15) : .clear)))
            .anchorPreference(key: OverlayAnchorsKey.self, value: .bounds) { OverlayAnchors(token: isFirstSelected ? $0 : nil) }
            .onHover { inside in
                guard let tok, let tokStart else { return }
                hovered = inside ? tokStart : (hovered == tokStart ? nil : hovered)
                if inside, model.lookupOnHover, tok.isWord, !NSEvent.modifierFlags.contains(.shift), dragAnchor == nil {
                    model.select(line: text, lineIndex: 0, start: tokStart, length: tok.text.count)
                }
            }
    }
}

/// Wrapping, centered horizontal layout for tokens.
struct FlowLayout: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        let w = rows.map(\.width).max() ?? 0
        let h = rows.map(\.height).reduce(0, +)
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(bounds.width, subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for i in row.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - s.height) / 2), proposal: .unspecified)
                x += s.width + spacing
            }
            y += row.height
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, sv) in subviews.enumerated() {
            let s = sv.sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + s.width > maxWidth && !rows[rows.count - 1].items.isEmpty { rows.append(Row()) }
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += s.width + (rows[rows.count - 1].items.count > 1 ? spacing : 0)
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, s.height)
        }
        return rows
    }
}

// MARK: - Lookup card

struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct LookupCard: View {
    @EnvironmentObject var model: PlayerModel
    @State private var query = ""
    @State private var contentHeight: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Look up…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.lookup(phrase: query) }
                Button { model.explain(line: model.selection?.line ?? model.learnLine ?? query) } label: { Label("Explain", systemImage: "sparkles") }
                    .help("Explain this line's grammar with AI (G)")
                Button { model.openWebDictionary(query.isEmpty ? model.selectedText : query) } label: { Image(systemName: "safari") }
                    .help("Search \(Languages.pack.webDictionary.name)")
                Button { model.copyCurrentLine() } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy line")
                Button { model.closeLookup() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Close (Esc)")
            }
            if model.results.isEmpty {
                Text(Languages.pack.dictionary != nil ? "No dictionary entry for “\(query)”." : "No \(Languages.learningInfo.name) dictionary yet: Explain (G) still works.")
                    .foregroundStyle(.secondary).font(.callout)
            } else {
                let list = VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.results.prefix(10)) { r in EntryView(result: r) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    list.background(GeometryReader { g in
                        Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
                    })
                }
                .frame(height: min(max(contentHeight, 40), 300))
                .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
            }
            Text("Drag across words or lines · double-click a word · triple-click the whole line · shift-click or ⇧←/→ to extend")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15)))
        .shadow(radius: 8)
        .onAppear { query = model.lookupQuery }
        .onChange(of: model.lookupQuery) { _, q in query = q }
    }
}

struct EntryView: View {
    var result: LookupResult

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    if let reading = result.reading {
                        Text(reading).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Text(result.headword).font(.system(size: 22, weight: .semibold))
                }
                SpeakButton(text: result.headword, reading: result.reading, size: 14)
                if result.entry.common {
                    Text("common").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Color.green.opacity(0.7))).foregroundStyle(.white)
                }
                if let lv = Languages.pack.levelLabel(result.headword, reading: result.reading) {
                    Text(lv).font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.7))).foregroundStyle(.white)
                        .help("\(Languages.pack.levelScaleName ?? "Level") \(lv) vocabulary")
                }
                if !result.reasons.isEmpty {
                    Text("« " + result.reasons.joined(separator: " « ")).font(.caption).foregroundStyle(.orange)
                }
                Spacer(minLength: 0)
            }
            let others = (result.entry.kanji + result.entry.kana).filter { $0 != result.headword && $0 != result.reading }
            if !others.isEmpty {
                Text("Also: " + others.prefix(5).joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(result.entry.senses.prefix(6).enumerated()), id: \.offset) { i, s in
                VStack(alignment: .leading, spacing: 1) {
                    let tags = (s.p + (s.m ?? [])).joined(separator: ", ")
                    if !tags.isEmpty, i == 0 || s.p != result.entry.senses[i - 1].p {
                        Text(tags).font(.caption2).foregroundStyle(.blue.opacity(0.9))
                    }
                    Text("\(i + 1). " + s.g.joined(separator: "; ")).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }
}

// MARK: - Settings

struct SettingsPopover: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        Form {
            ForEach(SubLang.allCases) { lang in
                Section(lang.label) {
                    Toggle("Show", isOn: Binding(get: { lang == .learn ? model.showLearn : model.showSupport },
                                                 set: { if lang == .learn { model.showLearn = $0 } else { model.showSupport = $0 } }))
                        .help(lang == .learn ? "Show \(Languages.learnName) subtitles (J)" : "Show \(Languages.supportName) subtitles (E)")
                    Picker("Source", selection: Binding(get: { model.sources[lang] ?? .none },
                                                        set: { model.setSource($0, for: lang) })) {
                        ForEach(model.availableSources(lang), id: \.0.tag) { s in Text(s.1).tag(s.0) }
                    }
                    .help("Which subtitle track or file to use")
                    Button("Load Subtitle File…") { model.loadSubtitlePanel(lang) }.help("Pick an .srt, .ass or .vtt file for this video")
                    HStack {
                        Text("Timing")
                        Spacer()
                        Button("−100 ms") { model.adjustOffset(lang, by: -100) }.help(lang == .learn ? "Show \(Languages.learnName) earlier ([)" : "Show \(Languages.supportName) earlier (⇧[)")
                        Text("\(lang == .learn ? model.learnOffsetMs : model.supportOffsetMs) ms").monospacedDigit().frame(width: 70)
                        Button("+100 ms") { model.adjustOffset(lang, by: 100) }.help(lang == .learn ? "Show \(Languages.learnName) later (])" : "Show \(Languages.supportName) later (⇧])")
                        Button("Reset") { model.adjustOffset(lang, by: -(lang == .learn ? model.learnOffsetMs : model.supportOffsetMs)) }.help("Back to 0 ms")
                    }
                    if lang == .learn {
                        HStack {
                            Text(model.isAligning ? "Detecting timing…" : (model.offsetNote ?? "Shortcuts: [ earlier, ] later (saved for this video)"))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Re-detect") { model.redetectOffset() }.disabled(model.isAligning).help("Line the \(Languages.learnName) subtitles up with the audio again")
                        }
                        Toggle("Auto-align \(Languages.learnName) timing for new videos", isOn: Binding(get: { model.autoAlign }, set: { model.autoAlign = $0 }))
                            .help("Match \(Languages.learnName) subtitle timing to the audio when a video opens")
                    } else {
                        Text("Shortcuts: ⇧[ earlier, ⇧] later (saved for this video)").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Size")
                        Slider(value: Binding(get: { lang == .learn ? model.learnFontSize : model.supportFontSize },
                                              set: { if lang == .learn { model.learnFontSize = $0 } else { model.supportFontSize = $0 } }),
                               in: 12...60).help("Subtitle font size")
                    }
                }
            }
            Section("Lookup") {
                if let reading = Languages.pack.readingName {
                    Toggle("Show \(reading.lowercased()) above the \(Languages.learnName) line", isOn: $model.showFurigana).help("Small readings above words that need them")
                }
                Toggle("Look up words on hover (not just click)", isOn: Binding(get: { model.lookupOnHover }, set: { model.lookupOnHover = $0 }))
                    .help("Show the dictionary card as soon as the mouse is over a word")
            }
            Section {
                SettingsLink { Text("More settings: languages, AI, voice, known words…") }
                    .help("Open the Settings window (⌘,)")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
    }
}


// MARK: - Grammar explanation panel

struct ExplainPanel: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        ScrollView {
            if let st = model.explainState {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Explain", systemImage: "sparkles").font(.system(size: PanelText.pt(13), weight: .semibold))
                        Spacer()
                        if st.fromCache { Text("cached").font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary) }
                        Button { model.copyText(st.line, label: "\(Languages.learnName) line") } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy the \(Languages.learnName) line")
                        if !st.text.isEmpty {
                            Button { model.copyText(st.text, label: "explanation") } label: { Image(systemName: "doc.plaintext") }
                                .buttonStyle(.borderless).help("Copy the explanation")
                        }
                        Button { model.closeExplain() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
                            .help("Close (Esc)")
                    }
                    Text(st.line).font(.system(size: PanelText.pt(22), weight: .semibold)).textSelection(.enabled)
                    HStack(spacing: 14) {
                        SpeakButton(text: st.line, size: PanelText.pt(15))
                        Button { model.playOriginal(line: st.line) } label: { Label("Play original", systemImage: "play.circle") }
                            .buttonStyle(.borderless)
                            .help("Replay this line's audio from the episode, then return here")
                            .disabled(model.cue(for: st.line) == nil)
                    }
                    if !st.text.isEmpty { MarkdownExplanation(text: st.text) }
                    if st.loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(PanelText.size >= 15 ? .regular : .small)
                            Text(st.text.isEmpty ? "Asking Claude (\(st.model))…" : "Writing…").foregroundStyle(.secondary)
                        }
                    }
                    if let err = st.error {
                        Text(err).foregroundStyle(.red).textSelection(.enabled)
                        Button("Try Again") { model.explain(line: st.line) }.help("Ask Claude again")
                    }
                    if let t = st.timing {
                        Text("\(st.model) · \(t.summary)").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary)
                    }
                }
                .textSelection(.enabled)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Renders the small Markdown dialect the Explain prompt asks for, line by line, so a
/// half-written answer already looks right while it streams.
/// Text size of the side panels (Explain, Episode Prep). Sizes in the panels are written for the 13 pt
/// macOS body size and scaled by `pt`; Settings ▸ General and ⌘+ / ⌘− change it.
enum PanelText {
    static let key = "panelTextSize"
    static let defaultSize: Double = 17
    static let range: ClosedRange<Double> = 12...26
    static var size: Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v == 0 ? defaultSize : min(max(v, range.lowerBound), range.upperBound)
    }
    static func pt(_ base: CGFloat) -> CGFloat { (base * size / 13).rounded() }
    static func step(_ delta: Double) {
        UserDefaults.standard.set(min(max(size + delta, range.lowerBound), range.upperBound), forKey: key)
    }
}

/// Renders the free-form Markdown answer: headings, paragraphs, bullet and numbered lists (nested), quotes,
/// tables, code blocks and rules. Bold forms in the learning language are orange and speakable.
struct MarkdownExplanation: View {
    var text: String

    enum Block {
        case heading(Int, String), para(String), bullet(Int, String), numbered(Int, String, String)
        case quote(String), table([[String]]), code(String), rule
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        let lines = text.components(separatedBy: "\n")
            // Older saved explanations have a word-by-word "Literal" gloss; it is not shown.
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("**Literal:**") }
        var i = 0
        func indent(_ l: String) -> Int { l.prefix(while: { $0 == " " || $0 == "\t" }).count / 2 }
        while i < lines.count {
            let raw = lines[i], t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { i += 1; continue }
            if t.hasPrefix("```") {
                var code: [String] = []; i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                out.append(.code(code.joined(separator: "\n"))); i += 1; continue
            }
            if t.hasPrefix("|") {
                var rows: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let r = lines[i].trimmingCharacters(in: .whitespaces)
                    let cells = r.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { rows.append(cells) }
                    i += 1
                }
                out.append(.table(rows)); continue
            }
            if t == "---" || t == "***" || t == "___" { out.append(.rule); i += 1; continue }
            if t.hasPrefix("#") {
                let level = t.prefix(while: { $0 == "#" }).count
                out.append(.heading(level, t.dropFirst(level).trimmingCharacters(in: .whitespaces))); i += 1; continue
            }
            if t.hasPrefix(">") { out.append(.quote(t.drop(while: { $0 == ">" || $0 == " " }).description)); i += 1; continue }
            if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") {
                out.append(.bullet(indent(raw), String(t.dropFirst(2)))); i += 1; continue
            }
            if let r = t.range(of: "^[0-9]+[.)] ", options: .regularExpression) {
                out.append(.numbered(indent(raw), String(t[r]).trimmingCharacters(in: .whitespaces), String(t[r.upperBound...]))); i += 1; continue
            }
            out.append(.para(t)); i += 1
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PanelText.pt(8)) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, b in block(b) }
        }
        .lineSpacing(PanelText.pt(3))
    }

    @ViewBuilder func block(_ b: Block) -> some View {
        switch b {
        case .heading(let level, let t):
            Text(Self.inline(t, accent: false))
                .font(level <= 1 ? .system(size: PanelText.pt(15)).weight(.bold) : level == 2 ? .system(size: PanelText.pt(13), weight: .semibold) : .system(size: PanelText.pt(11)).weight(.semibold))
                .padding(.top, level <= 2 ? 8 : 4)
        case .para(let t):
            HStack(alignment: .firstTextBaseline) {
                Text(Self.inline(t, accent: true))
                if let (word, reading) = Self.learningHead(t), t.hasPrefix("**") && t.count < 80 {
                    Spacer(minLength: 0)
                    SpeakButton(text: word, reading: reading, size: PanelText.pt(12))
                }
            }
        case .bullet(let level, let t):
            item(marker: level == 0 ? "•" : "◦", level: level, t)
        case .numbered(let level, let n, let t):
            item(marker: n, level: level, t)
        case .quote(let t):
            Text(Self.inline(t, accent: false)).italic().foregroundStyle(.secondary)
                .padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(.secondary.opacity(0.4)).frame(width: 3) }
        case .table(let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { ri, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(Self.inline(cell, accent: ri > 0)).font(ri == 0 ? .system(size: PanelText.pt(12)).weight(.semibold) : .system(size: PanelText.pt(12)))
                        }
                    }
                    if ri == 0 { Divider() }
                }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.08)))
        case .code(let c):
            Text(c).font(.system(size: PanelText.pt(12), design: .monospaced)).textSelection(.enabled)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.1)))
        case .rule:
            Divider()
        }
    }

    func item(marker: String, level: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker).foregroundStyle(.secondary).monospacedDigit()
            Text(Self.inline(t, accent: true))
            if let (word, reading) = Self.learningHead(t) {
                Spacer(minLength: 0)
                SpeakButton(text: word, reading: reading, size: PanelText.pt(12))
            }
        }
        .padding(.leading, CGFloat(level) * 16)
    }

    /// "**食べる** (たべる) — …" → ("食べる", "たべる"); nil when the bold text has no Japanese.
    static func learningHead(_ s: String) -> (String, String?)? {
        guard let m = s.range(of: "^\\*\\*([^*]+)\\*\\*", options: .regularExpression) else { return nil }
        let word = String(s[m]).replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        guard word.contains(where: Languages.pack.isLearningChar) else { return nil }
        var reading: String?
        let rest = s[m.upperBound...]
        if let r = rest.range(of: "^\\s*[（(]([ぁ-ゖァ-ヺー・\\s]+)[）)]", options: .regularExpression) {
            reading = String(rest[r]).trimmingCharacters(in: CharacterSet(charactersIn: " （）()"))
        }
        return (word, reading)
    }

    /// Inline Markdown (**bold**, *italic*, `code`); bold Japanese forms are shown in orange.
    static func inline(_ s: String, accent: Bool) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        guard accent else { return a }
        for run in a.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            a[run.range].foregroundColor = .orange
            a[run.range].font = .system(size: PanelText.pt(16), weight: .semibold)
        }
        return a
    }
}

// MARK: - Episode vocab panel

/// Episode Prep's model menu: shows the current model, switches it, and regenerates with it.
struct PrepModelMenu: View {
    @EnvironmentObject var model: PlayerModel
    var busy: Bool

    var body: some View {
        Menu {
            Picker("Model for Episode Prep", selection: Binding(get: { AI.prepModel }, set: { AI.prepModel = $0; model.objectWillChange.send() })) {
                ForEach(AI.models, id: \.id) { Text("\($0.label) — \($0.note)").tag($0.id) }
            }
            .pickerStyle(.inline)
            Picker("Words: \(EpisodeVocab.wordCount)", selection: Binding(get: { EpisodeVocab.wordCount }, set: { EpisodeVocab.wordCount = $0; model.objectWillChange.send() })) {
                ForEach(EpisodeVocab.wordCountChoices, id: \.self) { Text("\($0) words").tag($0) }
            }
            Picker("Grammar points: \(EpisodeGrammar.pointCount)", selection: Binding(get: { EpisodeGrammar.pointCount }, set: { EpisodeGrammar.pointCount = $0; model.objectWillChange.send() })) {
                ForEach(EpisodeGrammar.pointCountChoices, id: \.self) { Text("\($0) points").tag($0) }
            }
            Divider()
            Button(regenerateTitle) { model.openVocab(regenerate: true) }.disabled(busy)
        } label: {
            Text(AI.label(AI.prepModel)).font(.system(size: PanelText.pt(10)))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("New Episode Prep lists: \(EpisodeVocab.wordCount) words and \(EpisodeGrammar.pointCount) grammar points with \(AI.label(AI.prepModel)). Click to change, or to regenerate this list")
    }

    /// "Regenerate with Sonnet", or "Regenerate with 15 words" when the open list has a different size.
    var regenerateTitle: String {
        let n = EpisodeVocab.wordCount
        let saved = model.vocabState?.result.map { $0.requested ?? 10 }
        let savedG = model.vocabState?.result.map { $0.grammarRequested ?? 8 }
        let g = EpisodeGrammar.pointCount
        let parts = [saved != nil && saved != n ? "\(n) words" : nil, savedG != nil && savedG != g ? "\(g) grammar points" : nil].compactMap { $0 }
        let words = parts.isEmpty ? nil : parts.joined(separator: ", ")
        let m = model.vocabState?.result.map { $0.model != AI.prepModel } == true ? AI.label(AI.prepModel) : nil
        switch (m, words) {
        case let (m?, w?): return "Regenerate with \(m), \(w)"
        case let (m?, nil): return "Regenerate with \(m)"
        case let (nil, w?): return "Regenerate with \(w)"
        default: return "Regenerate"
        }
    }
}

struct VocabPanel: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        ScrollView {
            if let st = model.vocabState {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("Episode Prep", systemImage: "character.book.closed").font(.system(size: PanelText.pt(13), weight: .semibold)).lineLimit(1).fixedSize()
                        Spacer()
                        PrepModelMenu(busy: st.loading || st.grammarLoading)
                        Button { model.openVocab(regenerate: true) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help("Regenerate vocab and grammar (skips what you marked as known)")
                            .disabled(st.loading || st.grammarLoading)
                        Button { model.closeVocab() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
                            .help("Close (Esc)")
                    }
                    Text(model.current?.name ?? st.video.deletingPathExtension().lastPathComponent)
                        .font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary).lineLimit(2)
                    Picker("", selection: Binding(get: { model.vocabState?.tab ?? .vocab }, set: { model.vocabState?.tab = $0 })) {
                        Text(st.result.map { "Key words \($0.words.count)" } ?? "Key words").tag(PrepTab.vocab)
                        Text(st.grammar.map { "Grammar \($0.count)" } ?? "Grammar").tag(PrepTab.grammar)
                        Text(st.allWords.map { "All \($0.count)" } ?? "All").tag(PrepTab.all)
                        if !model.lookedUp.isEmpty { Text("Review \(model.lookedUp.count)").tag(PrepTab.review) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help("Key words and Grammar: picked by AI. All: every word in the episode. Review: words you looked up")
                    switch st.tab {
                    case .vocab: vocab(st)
                    case .grammar: grammar(st)
                    case .all: AllWordsView(words: st.allWords)
                    case .review: ReviewView()
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder func loading(since: Date, _ text: String, _ hint: String) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            HStack(spacing: 6) {
                ProgressView().controlSize(PanelText.size >= 15 ? .regular : .small)
                Text(text).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(ctx.date.timeIntervalSince(since))) s").monospacedDigit().foregroundStyle(.tertiary)
            }
        }
        Text(hint).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
    }

    @ViewBuilder func vocab(_ st: VocabState) -> some View {
        if st.loading {
            loading(since: st.started, st.phase, "Picking the \(st.result?.requested ?? EpisodeVocab.wordCount) words that matter most for this episode. Usually 10–30 s; you can keep watching.")
        }
        if let err = st.error {
            Text(err).foregroundStyle(.red).textSelection(.enabled)
            Button("Try Again") { model.openVocab(regenerate: true) }.help("Build the vocab list again")
        }
        if let r = st.result {
            if let n = r.requested, r.words.count < n {
                Text("Only \(r.words.count) words found (you asked for \(n)). The All tab lists every word in the episode.")
                    .font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
            }
            ForEach(Array(r.words.enumerated()), id: \.offset) { i, w in VocabCard(index: i + 1, word: w) }
            Text("\(st.fromCache ? "Saved list · " : "")made with \(AI.label(r.model)) · \(r.candidates) candidates · \(Int(r.seconds.rounded())) s · \(r.usage)")
                .font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder func grammar(_ st: VocabState) -> some View {
        if st.grammarLoading {
            loading(since: st.grammarStarted, "Asking Claude (\(AI.label(EpisodeGrammar.model))) for the episode's key grammar…",
                    "Picking the \(EpisodeGrammar.pointCount) grammar points that matter most for following this episode's dialogue.")
        }
        if let err = st.grammarError {
            Text(err).foregroundStyle(.red).textSelection(.enabled)
            Button("Try Again") { model.regenerateGrammar() }.help("Build the grammar list again")
        }
        if let g = st.grammar {
            ForEach(Array(g.enumerated()), id: \.offset) { i, p in GrammarCard(index: i + 1, point: p) }
            if let sec = st.grammarSeconds {
                Text("\(st.fromCache ? "Saved list · " : "")made with \(AI.label(st.grammarModel ?? st.result?.model ?? EpisodeGrammar.model)) · \(Int(sec.rounded())) s · \(st.grammarUsage ?? "")").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary)
            }
        }
        PatternsSection(patterns: st.allPatterns)
    }
}

/// An example line from the episode: timestamp jumps there; the grammar part is highlighted; 🔊 speaks it.
struct ExampleRow: View {
    @EnvironmentObject var model: PlayerModel
    var example: VocabExample

    var highlighted: AttributedString {
        var a = AttributedString(example.learn)
        if let hit = example.hit, let r = a.range(of: hit) {
            a[r].foregroundColor = .orange
            a[r].font = .system(size: 14, weight: .semibold)
        }
        return a
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { model.jump(to: example) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(EpisodeVocab.timestamp(example.start)).font(.system(size: PanelText.pt(10)).monospacedDigit()).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(highlighted).font(.system(size: PanelText.pt(14)))
                        if let support = example.support { Text(support).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary) }
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump to \(EpisodeVocab.timestamp(example.start))")
            SpeakButton(text: example.learn, size: PanelText.pt(11))
        }
        .padding(.leading, 28)
    }
}

struct GrammarCard: View {
    @EnvironmentObject var model: PlayerModel
    var index: Int
    var point: GrammarPoint

    var known: Bool { model.knownGrammar.contains(point.pattern) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(index)").font(.system(size: PanelText.pt(13), weight: .semibold)).foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                Text(point.pattern).font(.system(size: PanelText.pt(18), weight: .semibold)).foregroundStyle(.orange)
                if !point.register.isEmpty {
                    Text(point.register).font(.system(size: PanelText.pt(10)).weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                }
                Spacer()
            }
            Text(point.meaning).font(.system(size: PanelText.pt(14), weight: .medium)).padding(.leading, 28)
            if !point.formation.isEmpty {
                Text(point.formation).font(.system(size: PanelText.pt(12))).foregroundStyle(.secondary).padding(.leading, 28)
            }
            ForEach(point.examples, id: \.self) { e in ExampleRow(example: e) }
            Button(known ? "Known ✓" : "I know this") { model.markGrammarKnown(point.pattern, !known) }
                .help(known ? "Remove from your known grammar" : "Add to your known grammar; future lists skip it")
                .controlSize(PanelText.size >= 15 ? .regular : .small)
                .padding(.leading, 28)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .opacity(known ? 0.5 : 1)
        .textSelection(.enabled)
    }
}

struct VocabCard: View {
    @EnvironmentObject var model: PlayerModel
    var index: Int
    var word: VocabWord

    var known: Bool { model.knownWords.contains(word.word) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                Text("\(index)").font(.system(size: PanelText.pt(13), weight: .semibold)).foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                VStack(alignment: .leading, spacing: 0) {
                    if !word.reading.isEmpty { Text(word.reading).font(.system(size: PanelText.pt(12))).foregroundStyle(.secondary) }
                    Text(word.word).font(.system(size: PanelText.pt(26), weight: .semibold))
                }
                SpeakButton(text: word.word, reading: word.reading.isEmpty ? nil : word.reading, size: PanelText.pt(15)).padding(.bottom, 5)
                if !word.level.isEmpty {
                    Text(word.level).font(.system(size: PanelText.pt(10)).weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .padding(.bottom, 5)
                }
                Spacer()
                Text("×\(word.count)").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary).padding(.bottom, 5)
                    .help("Appears \(word.count) times in this episode")
            }
            Text(word.meaning).font(.system(size: PanelText.pt(15), weight: .medium)).padding(.leading, 28)
            if !word.note.isEmpty {
                Text(word.note).font(.system(size: PanelText.pt(12))).foregroundStyle(.secondary).padding(.leading, 28)
            }
            ForEach(word.examples, id: \.self) { e in ExampleRow(example: e) }
            HStack(spacing: 12) {
                Button(known ? "Known ✓" : "I know this") { known ? model.unmarkKnown(word.word) : model.markKnown(word.word) }
                    .help(known ? "Remove from your known words" : "Add to your known words; future lists skip it")
                Button { model.lookup(phrase: word.word) } label: { Label("Dictionary", systemImage: "book") }
                    .help("Look it up in the dictionary")
            }
            .controlSize(PanelText.size >= 15 ? .regular : .small)
            .padding(.leading, 28)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .opacity(known ? 0.5 : 1)
        .textSelection(.enabled)
    }
}

// MARK: - Natural voice (VOICEVOX) settings

struct NaturalVoiceSettings: View {
    @EnvironmentObject var model: PlayerModel
    @ObservedObject var vv = Voicevox.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch vv.state {
            case .notInstalled:
                HStack {
                    Text("Natural \(Languages.learnName) voice (VOICEVOX, free, runs on this Mac)").font(.caption)
                    Spacer()
                    Button("Download (\(Voicevox.totalDownloadMB) MB)") { Voicevox.shared.download() }
                        .help("Download the free VOICEVOX voice for natural \(Languages.learnName) pronunciation")
                }
            case .downloading(let f, let what):
                HStack {
                    ProgressView(value: f).frame(width: 160)
                    Text(what).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { Voicevox.shared.cancelDownload() }.help("Stop the download")
                }
            case .installed, .ready, .failed:
                Toggle("Use the natural voice (VOICEVOX)", isOn: Binding(get: { Voicevox.enabled },
                                                                          set: { Voicevox.enabled = $0; model.objectWillChange.send(); vv.objectWillChange.send() }))
                    .help("Off: use Apple's \(Languages.learnName) voice")
                Picker("Voice", selection: $vv.voiceStyle) {
                    ForEach(Voicevox.voices) { Text($0.name).tag($0.style) }
                }
                .onChange(of: vv.voiceStyle) { _, _ in Voicevox.shared.prepare() }
                .help("Which VOICEVOX speaker to use")
                HStack {
                    Button("Test") { Speech.shared.speak(Languages.pack.sampleSentence) }.help("Play a sample sentence")
                    if let l = Speech.shared.lastLatency { Text(String(format: "last clip %.2f s", l)).font(.caption2).foregroundStyle(.tertiary) }
                    Spacer()
                    Button("Remove Downloaded Voices") { Voicevox.shared.remove() }.help("Delete the VOICEVOX files from this Mac")
                }
                if case .failed(let e) = vv.state { Text("VOICEVOX error: \(e). Using Apple's voice instead.").font(.caption).foregroundStyle(.red) }
                Text("Credit: \(Voicevox.voices.map(\.credit).joined(separator: ", ")). VOICEVOX CORE \(Voicevox.coreVersion) (MIT), Open JTalk dictionary. \(vv.voice.note)")
                    .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }
}

// MARK: - Episode Prep: every word, every pattern, review

/// A row's small icon button (borderless, fixed size).
private struct RowIcon: View {
    var symbol: String
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12)) }
            .buttonStyle(.borderless).help(help)
    }
}

/// All words: every word in the episode in order of first appearance, with a filter box.
struct AllWordsView: View {
    @EnvironmentObject var model: PlayerModel
    var words: [EpisodeWord]?
    @State private var filter = ""
    @State private var hideKnown = false
    @State private var showEasy = false

    var body: some View {
        if let words {
            let known = model.knownWords
            let level = Languages.learnerLevel
            let easy = words.filter { level.isEasy($0.level) }.count
            let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = words.filter { w in
                (!hideKnown || known.isDisjoint(with: w.forms)) && (showEasy || !level.isEasy(w.level)) &&
                (q.isEmpty || w.word.contains(q) || (w.reading ?? "").contains(q) || w.gloss.lowercased().contains(q))
            }
            HStack {
                TextField("Filter words or meanings", text: $filter).textFieldStyle(.roundedBorder)
                    .help("Show only words whose spelling, reading or meaning contains this")
                Toggle("Hide known", isOn: $hideKnown).toggleStyle(.checkbox).fixedSize()
                    .help("Hide words you marked as known")
            }
            Text("\(words.count) words in this episode, in the order they first appear (no AI). Click a time to jump there.")
                .font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
            if easy > 0 {
                Toggle("Show \(easy) easier words (your level: \(level.short))", isOn: $showEasy).toggleStyle(.checkbox)
                    .font(.system(size: PanelText.pt(10))).help("Words on the \(Languages.pack.levelScaleName ?? "level") lists at or below My level (Settings ▸ Languages) are hidden; tick to show them")
            }
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(shown) { w in WordRow(word: w, known: !known.isDisjoint(with: w.forms), lookedUp: model.isLookedUp(w.forms)) }
            }
        } else {
            HStack(spacing: 6) { ProgressView().controlSize(PanelText.size >= 15 ? .regular : .small); Text("Finding every word…").foregroundStyle(.secondary) }
        }
    }
}

struct WordRow: View {
    @EnvironmentObject var model: PlayerModel
    var word: EpisodeWord
    var known: Bool
    var lookedUp: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { model.jump(to: word.first) } label: {
                Text(EpisodeVocab.timestamp(word.first.start)).font(.system(size: PanelText.pt(10)).monospacedDigit()).foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain).frame(width: 36, alignment: .trailing)
            .help("Jump to its first line: \(word.first.learn)")
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(word.word).font(.system(size: PanelText.pt(16), weight: .semibold))
                    if let r = word.reading { Text(r).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary) }
                    if let lv = Languages.pack.levelLabel(word.level) {
                        Text(lv).font(.system(size: PanelText.pt(9), weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                            .help("\(Languages.pack.levelScaleName ?? "Level") \(lv) vocabulary")
                    }
                    if lookedUp {
                        Image(systemName: "magnifyingglass").font(.system(size: PanelText.pt(10))).foregroundStyle(.orange)
                            .help("You looked this up while watching")
                    }
                }
                Text(word.gloss).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Text("×\(word.count)").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary).help("Appears \(word.count) times")
            SpeakButton(text: word.word, reading: word.reading, size: PanelText.pt(11))
            RowIcon(symbol: "book", help: "Look it up in the dictionary") { model.lookup(phrase: word.word) }
            RowIcon(symbol: known ? "checkmark.circle.fill" : "checkmark.circle",
                    help: known ? "Known: click to remove from your known words" : "I know this: add to your known words") {
                known ? word.forms.forEach { model.unmarkKnown($0) } : model.markKnown(word.word)
            }
        }
        .padding(.vertical, 3)
        .opacity(known ? 0.45 : 1)
        .textSelection(.enabled)
    }
}

/// Every grammar pattern and conjugation found locally, under the AI's key points.
struct PatternsSection: View {
    @EnvironmentObject var model: PlayerModel
    var patterns: [PatternHit]?
    @State private var expanded: Set<String> = []

    var body: some View {
        if let patterns, !patterns.isEmpty {
            Divider().padding(.vertical, 4)
            Text("Every pattern in this episode (\(patterns.count))").font(.system(size: PanelText.pt(13), weight: .semibold))
            Text("Found by the app, no AI: conjugations and common patterns with how many lines use them. Explain asks Claude about an example line.")
                .font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
            ForEach(patterns) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button {
                            if expanded.contains(p.id) { expanded.remove(p.id) } else { expanded.insert(p.id) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: expanded.contains(p.id) ? "chevron.down" : "chevron.right").font(.system(size: PanelText.pt(10)))
                                Text(p.label).font(.system(size: PanelText.pt(14), weight: .semibold)).foregroundStyle(.orange)
                            }
                        }
                        .buttonStyle(.plain).help(expanded.contains(p.id) ? "Hide examples" : "Show examples")
                        Spacer()
                        Text("\(p.count) line\(p.count == 1 ? "" : "s")").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary)
                        if let e = p.examples.first {
                            Button("Explain") { model.explain(line: e.learn) }.controlSize(PanelText.size >= 15 ? .regular : .small)
                                .help("Explain the first example line with AI (G); V brings you back here")
                        }
                    }
                    ForEach(expanded.contains(p.id) ? p.examples : Array(p.examples.prefix(1)), id: \.self) { e in ExampleRow(example: e) }
                }
                .padding(.vertical, 2)
            }
        } else if patterns == nil {
            HStack(spacing: 6) { ProgressView().controlSize(PanelText.size >= 15 ? .regular : .small); Text("Finding every pattern…").foregroundStyle(.secondary) }
        }
    }
}

/// Review: words looked up while watching this episode.
struct ReviewView: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        Text("Words you looked up in this episode, most recent last.").font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
        ForEach(model.lookedUp) { w in
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(w.word).font(.system(size: PanelText.pt(18), weight: .semibold))
                    if let r = w.reading, r != w.word { Text(r).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary) }
                    if w.times > 1 { Text("×\(w.times)").font(.system(size: PanelText.pt(10))).foregroundStyle(.tertiary).help("Looked up \(w.times) times") }
                    Spacer()
                    SpeakButton(text: w.word, reading: w.reading, size: PanelText.pt(11))
                    RowIcon(symbol: "book", help: "Look it up in the dictionary") { model.lookup(phrase: w.word) }
                    let known = model.knownWords.contains(w.word)
                    RowIcon(symbol: known ? "checkmark.circle.fill" : "checkmark.circle",
                            help: known ? "Known: click to remove from your known words" : "I know this: add to your known words") {
                        known ? model.unmarkKnown(w.word) : model.markKnown(w.word)
                    }
                    RowIcon(symbol: "xmark", help: "Remove from this list") { model.forgetLookup(w.word) }
                }
                Text(w.gloss).font(.system(size: PanelText.pt(10))).foregroundStyle(.secondary)
                ExampleRow(example: VocabExample(learn: w.line, support: nil, start: w.start))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .textSelection(.enabled)
        }
    }
}
