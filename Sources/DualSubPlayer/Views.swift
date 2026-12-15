import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: PlayerModel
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
                        Toggle(isOn: Binding(get: { model.showJA }, set: { model.showJA = $0 })) { Text("JA") }
                            .help("Japanese subtitles (J)")
                        Toggle(isOn: Binding(get: { model.showEN }, set: { model.showEN = $0 })) { Text("EN") }
                            .help("English subtitles (E)")
                        Button { showSettings.toggle() } label: { Label("Subtitle Settings", systemImage: "captions.bubble") }
                            .popover(isPresented: $showSettings, arrowEdge: .bottom) { SettingsPopover().environmentObject(model) }
                    }
                }
                .navigationTitle(model.current?.name ?? "DualSub Player")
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
                    Button("Open Folder…") { model.openFolderPanel() }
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
                                    Badge(text: "JA", on: v.hasJA)
                                    Badge(text: "EN", on: v.hasEN)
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
                if model.showJA, let ja = model.jaLine {
                    JapaneseLine(text: ja, fontSize: scaled(model.jaFontSize, geo.size))
                        .onHover { model.hoverSubtitles($0) }
                        .transformAnchorPreference(key: OverlayAnchorsKey.self, value: .bounds) { v, a in v.box = a }
                }
                if model.showEN, let en = model.enLine {
                    Text(en)
                        .font(.system(size: scaled(model.enFontSize, geo.size), weight: .medium))
                        .foregroundStyle(Color(white: 0.92))
                        .multilineTextAlignment(.center)
                        .shadow(color: .black, radius: 2)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45)))
                        .textSelection(.enabled)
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

struct JapaneseLine: View {
    @EnvironmentObject var model: PlayerModel
    var text: String
    var fontSize: CGFloat
    @State private var hovered: Int?

    var body: some View {
        let rows = text.components(separatedBy: "\n")
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                VStack(spacing: 0) {
                    if model.showFurigana, let r = JMDict.reading(of: row), r != row {
                        Text(r).font(.system(size: fontSize * 0.45)).foregroundStyle(.white.opacity(0.75))
                    }
                    FlowLayout(spacing: 0) {
                        ForEach(JMDict.tokenize(row)) { tok in
                            tokenView(tok, row: row, rowIndex: idx)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.5)))
    }

    @ViewBuilder
    func tokenView(_ tok: JMDict.Token, row: String, rowIndex: Int) -> some View {
        let sel = model.selection
        let len = tok.text.count
        let isSelected = sel.map { $0.line == row && $0.lineIndex == rowIndex && tok.offset < $0.start + $0.length && tok.offset + len > $0.start } ?? false
        let isFirstSelected = sel.map { $0.line == row && $0.lineIndex == rowIndex && tok.offset <= $0.start && $0.start < tok.offset + len } ?? false
        Text(tok.text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(isSelected ? Color.yellow : Color.white)
            .shadow(color: .black, radius: 2)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isSelected ? Color.yellow.opacity(0.18) : (hovered == tok.offset && tok.isWord ? Color.white.opacity(0.15) : .clear))
            )
            .anchorPreference(key: OverlayAnchorsKey.self, value: .bounds) { OverlayAnchors(token: isFirstSelected ? $0 : nil) }
            .contentShape(Rectangle())
            .onHover { inside in
                hovered = inside ? tok.offset : (hovered == tok.offset ? nil : hovered)
                if inside, model.lookupOnHover, tok.isWord, !NSEvent.modifierFlags.contains(.shift) {
                    model.select(line: row, lineIndex: rowIndex, start: tok.offset, length: len)
                }
            }
            .onTapGesture {
                guard tok.isWord || NSEvent.modifierFlags.contains(.shift) else { return }
                model.select(line: row, lineIndex: rowIndex, start: tok.offset, length: len,
                             extend: NSEvent.modifierFlags.contains(.shift))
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
                Button { model.openJisho(query.isEmpty ? model.selectedText : query) } label: { Image(systemName: "safari") }
                    .help("Search jisho.org")
                Button { model.copyCurrentLine() } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy line")
                Button { model.closeLookup() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Close (Esc)")
            }
            if model.results.isEmpty {
                Text(JMDict.shared.isAvailable ? "No dictionary entry for “\(query)”." : "Dictionary not found in app bundle.")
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
            Text("Shift-click words to extend the selection · edit the field to look up any phrase")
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
                if result.entry.common {
                    Text("common").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Color.green.opacity(0.7))).foregroundStyle(.white)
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
                    Toggle("Show", isOn: Binding(get: { lang == .ja ? model.showJA : model.showEN },
                                                 set: { if lang == .ja { model.showJA = $0 } else { model.showEN = $0 } }))
                    Picker("Source", selection: Binding(get: { model.sources[lang] ?? .none },
                                                        set: { model.setSource($0, for: lang) })) {
                        ForEach(model.availableSources(lang), id: \.0.tag) { s in Text(s.1).tag(s.0) }
                    }
                    Button("Load Subtitle File…") { model.loadSubtitlePanel(lang) }
                    HStack {
                        Text("Timing")
                        Spacer()
                        Button("−100 ms") { model.adjustOffset(lang, by: -100) }
                        Text("\(lang == .ja ? model.jaOffsetMs : model.enOffsetMs) ms").monospacedDigit().frame(width: 70)
                        Button("+100 ms") { model.adjustOffset(lang, by: 100) }
                        Button("Reset") { model.adjustOffset(lang, by: -(lang == .ja ? model.jaOffsetMs : model.enOffsetMs)) }
                    }
                    if lang == .ja {
                        HStack {
                            Text(model.isAligning ? "Detecting timing…" : (model.offsetNote ?? "Shortcuts: [ earlier, ] later (saved for this video)"))
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Re-detect") { model.redetectOffset() }.disabled(model.isAligning)
                        }
                        Toggle("Auto-align Japanese timing for new videos", isOn: Binding(get: { model.autoAlign }, set: { model.autoAlign = $0 }))
                    } else {
                        Text("Shortcuts: ⇧[ earlier, ⇧] later (saved for this video)").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Size")
                        Slider(value: Binding(get: { lang == .ja ? model.jaFontSize : model.enFontSize },
                                              set: { if lang == .ja { model.jaFontSize = $0 } else { model.enFontSize = $0 } }),
                               in: 12...60)
                    }
                }
            }
            Section("Lookup") {
                Toggle("Pause while the mouse is over Japanese subtitles", isOn: Binding(get: { model.pauseOnHover }, set: { model.pauseOnHover = $0 }))
                Toggle("Look up words on hover (not just click)", isOn: Binding(get: { model.lookupOnHover }, set: { model.lookupOnHover = $0 }))
                Toggle("Show furigana above Japanese line", isOn: $model.showFurigana)
                Toggle("Play next episode automatically", isOn: Binding(get: { model.autoplayNext }, set: { model.autoplayNext = $0 }))
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 620)
    }
}
