import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Settings window
//
// One tab per area, macOS-style. Each pane is a grouped Form with short help text under the controls, a Reset
// button for its own settings, and a tooltip on every control. Per-video things (subtitle source, timing) stay in
// the Subtitle Settings popover in the toolbar.

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, languages, subtitles, ai, voice, known
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .languages: "Languages"
        case .subtitles: "Subtitles"
        case .ai: "AI"
        case .voice: "Voice"
        case .known: "Known Words"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .languages: "globe"
        case .subtitles: "captions.bubble"
        case .ai: "sparkles"
        case .voice: "speaker.wave.2"
        case .known: "checkmark.seal"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: PlayerModel
    @AppStorage("settingsTab") private var tab = SettingsTab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            ForEach(SettingsTab.allCases) { t in
                pane(t)
                    .tabItem { Label(t.title, systemImage: t.symbol) }
                    .tag(t.rawValue)
            }
        }
        .frame(width: 600, height: 560)
    }

    @ViewBuilder func pane(_ t: SettingsTab) -> some View {
        switch t {
        case .general: GeneralPane()
        case .languages: LanguagesPane()
        case .subtitles: SubtitlesPane()
        case .ai: AIPane()
        case .voice: VoicePane()
        case .known: KnownWordsPane()
        }
    }
}

/// Small grey help text under a control.
struct HelpText: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// "Reset <area>" at the bottom of a pane: removes the listed saved settings.
struct ResetSection: View {
    @EnvironmentObject var model: PlayerModel
    var area: String
    var keys: [String]
    var extra: () -> Void = {}
    var body: some View {
        Section {
            HStack {
                Spacer()
                Button("Reset \(area) Settings") {
                    keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
                    extra()
                    model.objectWillChange.send()
                }
                .help("Put the \(area.lowercased()) settings back to their defaults")
            }
        }
    }
}

// MARK: General

struct GeneralPane: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Play the next episode automatically", isOn: Binding(get: { model.autoplayNext }, set: { model.autoplayNext = $0 }))
                    .help("When a video ends, start the next one in the folder")
                Toggle("Pause while the mouse is over the \(Languages.learnName) line", isOn: Binding(get: { model.pauseOnHover }, set: { model.pauseOnHover = $0 }))
                    .help("Pauses so you can read; playback resumes when the mouse leaves")
            }
            Section("Looking up words") {
                Toggle("Look up words on hover (not just click)", isOn: Binding(get: { model.lookupOnHover }, set: { model.lookupOnHover = $0 }))
                    .help("Show the dictionary card as soon as the mouse is over a word")
            }
            Section("Getting ready in the background") {
                Toggle("Prepare an explanation when I pause", isOn: Binding(get: { model.prefetchExplain }, set: { model.prefetchExplain = $0 }))
                    .help("Start Explain in the background when playback pauses")
                HelpText("Starts Explain (G) for the line on screen whenever playback pauses, so it opens instantly. Uses AI for lines you may not open.")
                Toggle("Prepare Episode Prep for the next episode", isOn: Binding(get: { model.prepareVocabNext }, set: { model.prepareVocabNext = $0 }))
                    .help("Build the next episode's Episode Prep in the background")
                HelpText("When an episode starts, quietly builds the next episode's lists (V) so they open instantly. Uses AI once per episode.")
                Toggle("Translate new episodes with AI automatically", isOn: Binding(get: { model.autoTranslate }, set: { model.autoTranslate = $0 }))
                    .help("When a new episode opens, translate its \(Languages.learnName) subtitles into \(Languages.supportName) with AI")
                HelpText("For episodes with no \(Languages.supportName) subtitles. The translation is saved next to the video.")
            }
            ResetSection(area: "General", keys: ["autoplayNext", "pauseOnHover", "lookupOnHover", "prefetchExplain", "prepareVocabNext", "autoTranslate"])
        }
        .formStyle(.grouped)
    }
}

// MARK: Languages

struct LanguagesPane: View {
    @EnvironmentObject var model: PlayerModel
    @State private var folderPairs = Languages.folderPairs

    var body: some View {
        Form {
            Section {
                Picker("I'm learning", selection: Binding(get: { Languages.defaultLearning }, set: { setDefault(learning: $0) })) {
                    ForEach(Languages.all) { Text($0.name == $0.native ? $0.name : "\($0.name) · \($0.native)").tag($0.code) }
                }
                .help("The language of the top subtitle line: the one you look up, explain and prepare")
                Picker("My language", selection: Binding(get: { Languages.defaultSupport }, set: { setDefault(support: $0) })) {
                    ForEach(Languages.all) { Text($0.name == $0.native ? $0.name : "\($0.name) · \($0.native)").tag($0.code) }
                }
                .help("The language of the bottom subtitle line, and the language translations and explanations are written in")
                HelpText("The default for every folder. A folder can have its own pair (below); DualSub offers one when a folder's subtitles are in another language.")
            } header: { Text("Default languages") }

            Section("My \(Languages.learnName) level") {
                Picker("Level", selection: Binding(get: { Languages.learnerLevel }, set: { Languages.learnerLevel = $0; model.objectWillChange.send() })) {
                    ForEach(Languages.pack.learnerLevels) { Text($0.label).tag($0) }
                }
                .help("What counts as easy: Episode Prep and AI skip words and grammar at or below your level")
                HelpText(Languages.pack.levelScaleName.map { "On the \($0) scale. Words at or below your level are hidden in Episode Prep; Beginner also shows the most basic words." }
                         ?? "Tells the AI what you probably know already. Saved separately for each language you learn.")
            }

            if let folder = model.folder {
                Section("This folder: \(folder.lastPathComponent)") {
                    let own = Languages.pair(forFolder: folder.path)
                    Picker("Learning here", selection: Binding(get: { Languages.learning }, set: { setFolder(learning: $0) })) {
                        ForEach(Languages.all) { Text($0.name).tag($0.code) }
                    }
                    .help("The learning language for the videos in this folder")
                    Picker("My language here", selection: Binding(get: { Languages.support }, set: { setFolder(support: $0) })) {
                        ForEach(Languages.all) { Text($0.name).tag($0.code) }
                    }
                    .help("Your language for the videos in this folder")
                    HStack {
                        HelpText(own == nil || own == Languages.defaultPair ? "Uses the default languages." : "Has its own languages: \(own!.label).")
                        Spacer()
                        Button("Use Default") { model.setFolderPair(nil); folderPairs = Languages.folderPairs }
                            .disabled(own == nil).help("Forget this folder's own languages and use the default pair")
                    }
                }
            }

            let others = folderPairs.filter { $0.value != Languages.defaultPair }.sorted { $0.key < $1.key }
            if !others.isEmpty {
                Section("Folders with their own languages") {
                    ForEach(others, id: \.key) { path, pair in
                        HStack {
                            VStack(alignment: .leading) {
                                Text((path as NSString).lastPathComponent)
                                Text(pair.label).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove") { Languages.setPair(nil, forFolder: path); folderPairs = Languages.folderPairs; if path == model.folder?.path { model.languagesChanged() } }
                                .help("This folder goes back to the default languages")
                        }
                    }
                }
            }

            Section("What DualSub knows about \(Languages.learnName)") {
                Text(Languages.pack.dataDescription).font(.callout).fixedSize(horizontal: false, vertical: true)
                HelpText("Every language gets dual subtitles, Explain, Episode Prep and an Apple voice. A language pack adds a dictionary, levels and grammar detectors; Japanese has one so far.")
            }
        }
        .formStyle(.grouped)
    }

    func setDefault(learning: String? = nil, support: String? = nil) {
        if let learning { Languages.defaultLearning = learning }
        if let support { Languages.defaultSupport = support }
        model.languagesChanged()
    }

    func setFolder(learning: String? = nil, support: String? = nil) {
        let p = Languages.Pair(learning: learning ?? Languages.learning, support: support ?? Languages.support)
        model.setFolderPair(p)
        folderPairs = Languages.folderPairs
    }
}

// MARK: Subtitles

struct SubtitlesPane: View {
    @EnvironmentObject var model: PlayerModel
    @AppStorage(PanelText.key) private var panelTextSize = PanelText.defaultSize

    var body: some View {
        Form {
            Section("\(Languages.learnName) line (top)") {
                Toggle("Show", isOn: Binding(get: { model.showLearn }, set: { model.showLearn = $0 })).help("Show \(Languages.learnName) subtitles (J)")
                LabeledContent("Size") {
                    Slider(value: Binding(get: { model.learnFontSize }, set: { model.learnFontSize = $0 }), in: 12...60) { EmptyView() }
                        .help("\(Languages.learnName) subtitle font size")
                    Text("\(Int(model.learnFontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                if let reading = Languages.pack.readingName {
                    Toggle("Show \(reading.lowercased()) above the line", isOn: $model.showFurigana).help("Small readings above words that need them")
                }
            }
            Section("\(Languages.supportName) line (bottom)") {
                Toggle("Show", isOn: Binding(get: { model.showSupport }, set: { model.showSupport = $0 })).help("Show \(Languages.supportName) subtitles (E)")
                LabeledContent("Size") {
                    Slider(value: Binding(get: { model.supportFontSize }, set: { model.supportFontSize = $0 }), in: 12...60) { EmptyView() }
                        .help("\(Languages.supportName) subtitle font size")
                    Text("\(Int(model.supportFontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Section("Explain and Episode Prep") {
                LabeledContent("Text size") {
                    Slider(value: $panelTextSize, in: PanelText.range, step: 1) { EmptyView() }
                        .help("Text size in the Explain and Episode Prep panels (⌘+ / ⌘− while one is open)")
                    Text("\(Int(panelTextSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                HelpText("While a panel is open, ⌘+ and ⌘− change it too; ⌘0 goes back to \(Int(PanelText.defaultSize)) pt.")
            }
            Section("Timing") {
                Toggle("Line up \(Languages.learnName) subtitles with the audio for new videos", isOn: Binding(get: { model.autoAlign }, set: { model.autoAlign = $0 }))
                    .help("Match \(Languages.learnName) subtitle timing to the speech when a video opens")
                HelpText("Fine-tune any video with [ and ] (\(Languages.learnName)) or ⇧[ and ⇧] (\(Languages.supportName)); each video keeps its own timing. Subtitle sources and per-video timing are in the toolbar's subtitle button.")
            }
            ResetSection(area: "Subtitle", keys: ["showJA", "showEN", "jaFontSize", "enFontSize", "autoAlign", PanelText.key]) { model.showFurigana = false }
        }
        .formStyle(.grouped)
    }
}

// MARK: AI

struct AIPane: View {
    @EnvironmentObject var model: PlayerModel
    @AppStorage("aiBackend") private var backend = AIBackend.claudeCode.rawValue
    @AppStorage("claudePath") private var claudePath = ""
    @State private var apiKey = ""
    @State private var status = ""
    @State private var hasKey = ClaudeClient.storedAPIKey() != nil

    var body: some View {
        Form {
            Section("Connection") {
                Picker("Use", selection: $backend) {
                    ForEach(AIBackend.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.radioGroup).help("Where AI requests go")
                if backend == AIBackend.claudeCode.rawValue {
                    HelpText("Runs the Claude Code command-line tool on this Mac with your Claude subscription; requests count toward your plan's usage limits. Install Claude Code and run `claude` once in Terminal to sign in.")
                    TextField("claude path", text: $claudePath, prompt: Text("found automatically")).help("Path to the claude command; leave empty to find it automatically")
                } else {
                    HelpText("Uses the Anthropic API, billed per token to your Console account. Credentials: the key below, else ANTHROPIC_API_KEY, else your `ant auth login`.")
                    HStack {
                        SecureField(hasKey ? "API key saved in Keychain" : "sk-ant-…", text: $apiKey)
                        Button("Save") { ClaudeClient.storeAPIKey(apiKey); apiKey = ""; hasKey = ClaudeClient.storedAPIKey() != nil; check() }
                            .disabled(apiKey.isEmpty).help("Save the key in your Keychain")
                        Button("Remove") { ClaudeClient.storeAPIKey(nil); hasKey = false; check() }.disabled(!hasKey).help("Delete the saved key from your Keychain")
                    }
                }
                HStack {
                    Text(status.isEmpty ? "…" : status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer()
                    Button("Check") { check() }.help("Test the AI connection")
                }
            }
            Section("Models") {
                Picker("Explain with", selection: Binding(get: { AI.explainModel }, set: { UserDefaults.standard.set($0, forKey: "explainModel"); model.objectWillChange.send() })) {
                    ForEach(AI.models, id: \.id) { Text("\($0.label) (\($0.note))").tag($0.id) }
                }
                .help("Which Claude model Explain (G) uses")
                Picker("Episode Prep with", selection: Binding(get: { AI.prepModel }, set: { AI.prepModel = $0; model.objectWillChange.send() })) {
                    ForEach(AI.models, id: \.id) { Text("\($0.label) (\($0.note))").tag($0.id) }
                }
                .help("Which Claude model builds Episode Prep's word and grammar lists (V)")
                HelpText("Sonnet takes about 10–20 s per list; Opus picks more carefully but can take a minute or more; Haiku is quickest. Saved lists keep the model that made them; use Regenerate in Episode Prep to redo one.")
            }
            Section("Episode Prep") {
                Stepper("Key words: \(EpisodeVocab.wordCount)", value: Binding(get: { EpisodeVocab.wordCount }, set: { EpisodeVocab.wordCount = $0; model.objectWillChange.send() }), in: 5...30)
                    .help("How many key words Episode Prep picks for each episode (5–30)")
                Stepper("Grammar points: \(EpisodeGrammar.pointCount)", value: Binding(get: { EpisodeGrammar.pointCount }, set: { EpisodeGrammar.pointCount = $0; model.objectWillChange.send() }), in: 5...20)
                    .help("How many grammar points Episode Prep picks for each episode (5–20)")
            }
            Section("Usage") {
                Text("This session: \(model.aiUsageTotal.summary)").font(.callout)
                if let s = model.lastTranslationSummary { HelpText(s) }
            }
            ResetSection(area: "AI", keys: ["aiBackend", "claudePath", "explainModel", "prepModel", "prepWords", "prepGrammar"]) { check() }
        }
        .formStyle(.grouped)
        .onAppear(perform: check)
        .onChange(of: backend) { _, _ in check() }
    }

    func check() {
        status = "Checking…"
        DispatchQueue.global().async {
            let s = AI.statusDescription()
            DispatchQueue.main.async { status = s }
        }
    }
}

// MARK: Voice

struct VoicePane: View {
    @EnvironmentObject var model: PlayerModel

    var body: some View {
        Form {
            Section("\(Languages.learnName) pronunciation") {
                LabeledContent("Voice in use") {
                    Text(Speech.voiceDescription)
                    Button("Test") { Speech.shared.speak(Languages.pack.sampleSentence) }
                        .disabled(Languages.pack.sampleSentence.isEmpty).help("Play a sample sentence")
                }
                Toggle("Speak slowly", isOn: Binding(get: { Speech.slow }, set: { Speech.slow = $0; model.objectWillChange.send() }))
                    .help("Slower pronunciation for 🔊 and P")
            }
            if Languages.pack.hasNaturalVoice {
                Section("Natural voice (VOICEVOX)") {
                    NaturalVoiceSettings()
                }
            }
            Section("Apple voices for \(Languages.learnName)") {
                let voices = Speech.systemVoices()
                if voices.isEmpty {
                    HelpText("No \(Languages.learnName) voice is installed yet.")
                } else {
                    ForEach(voices.prefix(6), id: \.identifier) { v in
                        HStack {
                            Text(v.name)
                            Text(v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : "Basic").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(v.language).font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    HelpText(Speech.hasGoodVoice ? "DualSub uses the best one installed." :
                             "For much more natural speech, download an Enhanced or Premium \(Languages.learnName) voice in System Settings ▸ Accessibility ▸ Spoken Content ▸ System voice ▸ Manage Voices.")
                    Spacer()
                    Button("Manage Voices…") { Speech.openVoiceSettings() }.help("Open System Settings to download a better voice")
                }
            }
            ResetSection(area: "Voice", keys: ["speechSlow"])
        }
        .formStyle(.grouped)
    }
}

// MARK: Known words

struct KnownWordsPane: View {
    @EnvironmentObject var model: PlayerModel
    @State private var filter = ""
    @State private var grammar = EpisodeGrammar.knownGrammar()

    var body: some View {
        Form {
            Section {
                TextField("Search", text: $filter, prompt: Text("Search \(model.knownWords.count) words")).help("Filter the list")
                let words = model.knownWords.sorted().filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
                if words.isEmpty {
                    HelpText(model.knownWords.isEmpty ? "Words you mark as known in Episode Prep (✓) show up here and are left out of future lists." : "No match.")
                } else {
                    ForEach(words.prefix(300), id: \.self) { w in
                        HStack {
                            Text(w)
                            Spacer()
                            Button { model.knownWords.remove(w); EpisodeVocab.setKnownWords(model.knownWords) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Not known any more: \(w) can come back in Episode Prep")
                        }
                    }
                    if words.count > 300 { HelpText("…and \(words.count - 300) more. Search to find one.") }
                }
            } header: { Text("Known \(Languages.learnName) words") }

            Section {
                HStack {
                    Button("Import…") { importWords() }.help("Add words from a text file, one per line")
                    Button("Export…") { exportWords() }.disabled(model.knownWords.isEmpty).help("Save your known words to a text file, one per line")
                    Button("Copy") { model.copyText(model.knownWords.sorted().joined(separator: "\n"), label: "known words") }
                        .disabled(model.knownWords.isEmpty).help("Copy your known words, one per line")
                    Spacer()
                    Button("Clear All…", role: .destructive) { confirmClear() }.disabled(model.knownWords.isEmpty).help("Forget all known \(Languages.learnName) words")
                }
            }

            Section("Known grammar") {
                if grammar.isEmpty {
                    HelpText("Grammar points you mark as known in Episode Prep show up here.")
                } else {
                    ForEach(grammar.sorted(), id: \.self) { g in
                        HStack {
                            Text(g)
                            Spacer()
                            Button { grammar.remove(g); EpisodeGrammar.setKnownGrammar(grammar) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Not known any more: \(g) can come back in Episode Prep")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { grammar = EpisodeGrammar.knownGrammar() }
    }

    func importWords() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText]
        panel.message = "Choose a text file with one word per line"
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let words = text.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: { $0 == "\t" || $0 == "," }).first.map(String.init) ?? "" }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        model.knownWords.formUnion(words)
        EpisodeVocab.setKnownWords(model.knownWords)
        model.flash("Imported \(words.count) words")
    }

    func exportWords() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Known \(Languages.learnName) words.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? model.knownWords.sorted().joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func confirmClear() {
        let a = NSAlert()
        a.messageText = "Forget all \(model.knownWords.count) known \(Languages.learnName) words?"
        a.informativeText = "They will show up in Episode Prep again. Export them first to keep a copy."
        a.addButton(withTitle: "Forget All")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { model.knownWords = []; EpisodeVocab.setKnownWords([]) }
    }
}
