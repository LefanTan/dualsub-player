import SwiftUI
import AppKit

/// Every keyboard shortcut, in one list. The Shortcuts popover and Help menu read it, and the self-test
/// sends each single-key entry's `test` key through `KeyHandler` so this list can't drift from the handler.
struct Shortcut: Identifiable {
    let keys: String
    let action: String
    /// For the self-test: a key the handler must accept (nil for mouse actions and menu-only shortcuts).
    var test: (chars: String, code: UInt16, shift: Bool)? = nil
    var id: String { keys + action }
}

struct ShortcutGroup: Identifiable {
    let title: String
    let items: [Shortcut]
    var id: String { title }

    static let all: [ShortcutGroup] = [
        ShortcutGroup(title: "Playback", items: [
            Shortcut(keys: "Space", action: "Play / pause", test: (" ", 49, false)),
            Shortcut(keys: "← / →", action: "Back / forward 5 seconds", test: ("", 124, false)),
            Shortcut(keys: "⌘← / ⌘→", action: "Previous / next video"),
            Shortcut(keys: "F", action: "Full screen", test: ("f", 3, false)),
        ]),
        ShortcutGroup(title: "Subtitles", items: [
            Shortcut(keys: "A / D", action: "Previous / next line", test: ("d", 2, false)),
            Shortcut(keys: "S", action: "Replay the current line", test: ("s", 1, false)),
            Shortcut(keys: "J / E", action: "Show / hide the learning / your-language subtitles", test: ("j", 38, false)),
            Shortcut(keys: "[ / ]", action: "Learning-language timing −/+ 100 ms", test: ("]", 30, false)),
            Shortcut(keys: "⇧[ / ⇧]", action: "Your-language timing −/+ 100 ms", test: ("}", 30, true)),
            Shortcut(keys: "⇧⌘C", action: "Copy the current line"),
        ]),
        ShortcutGroup(title: "Learning", items: [
            Shortcut(keys: "Click / drag", action: "Look up a word or phrase"),
            Shortcut(keys: "⇧← / ⇧→", action: "Shrink / grow the selection"),
            Shortcut(keys: "⌘C", action: "Copy the selection (or the line)"),
            Shortcut(keys: "G", action: "Explain the line's grammar", test: ("g", 5, false)),
            Shortcut(keys: "V", action: "Episode Prep: vocab & grammar", test: ("v", 9, false)),
            Shortcut(keys: "P", action: "Hear the line (or selected word)", test: ("p", 35, false)),
        ]),
        ShortcutGroup(title: "Window", items: [
            Shortcut(keys: "?", action: "Show these shortcuts", test: ("?", 44, true)),
            Shortcut(keys: "Esc", action: "Close the lookup, Explain or Episode Prep", test: ("", 53, false)),
            Shortcut(keys: "⌘+ / ⌘−", action: "Bigger / smaller text in Explain and Episode Prep (⌘0 resets)"),
            Shortcut(keys: "⌘O", action: "Open a folder"),
            Shortcut(keys: "⌘,", action: "Settings (also the gear button)"),
        ]),
    ]
}

struct ShortcutsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard Shortcuts").font(.headline)
            // One grid for every group, so the key column lines up all the way down.
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                ForEach(ShortcutGroup.all) { g in
                    GridRow {
                        Text(g.title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, g.id == ShortcutGroup.all.first?.id ? 0 : 8)
                            .gridCellColumns(2)
                    }
                    ForEach(g.items) { s in
                        GridRow {
                            Text(s.keys).font(.system(.callout, design: .rounded).weight(.medium))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                                .gridColumnAlignment(.trailing)
                            Text(s.action).font(.callout)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 400)
    }
}

/// Toolbar tooltips. SwiftUI's `.help` on toolbar buttons never reaches the NSToolbarItem, so nothing shows
/// on hover there; `apply()` copies these onto the AppKit items (and their buttons) directly.
@MainActor
enum ToolbarTips {
    static func tip(_ key: String) -> String? {
        let m = PlayerModel.shared
        switch key {
        case "Copy Line": return "Copy the current subtitle line (⇧⌘C)"
        case "Explain": return "Explain the current line's grammar with AI (G)"
        case "Episode Prep": return m.hasLearningSubs ? "Episode Prep: key vocab and grammar to learn before watching (V)"
                                                      : "Episode Prep needs \(Languages.learnName) subtitles for this episode"
        case Languages.learnTag: return "Show / hide \(Languages.learnName) subtitles (J)"
        case Languages.supportTag: return "Show / hide \(Languages.supportName) subtitles (E)"
        case "Subtitle Settings": return "Subtitle settings: sources, timing, size, lookup"
        case "Keyboard Shortcuts": return "Keyboard shortcuts (?)"
        case "Settings": return "Settings: languages, subtitles, AI, voice, known words (⌘,)"
        case "Hide Sidebar", "Show Sidebar": return "Show / hide the video list"
        default: return nil
        }
    }

    static func apply() {
        for w in NSApp.windows {
            for item in w.toolbar?.items ?? [] {
                let button = item.view?.subviews.first as? NSButton
                let key = item.label.isEmpty ? (button?.title ?? "") : item.label
                guard let t = tip(key) else { continue }
                if item.toolTip != t { item.toolTip = t }
                if let button, button.toolTip != t { button.toolTip = t }
            }
        }
    }
}
