# How DualSub Player works

Technical notes moved from the README. Everything here describes the current code.

## Languages

DualSub has two roles: the **learning language** (top line; looked up, explained, prepped) and **your language**
(bottom line; translations and explanations are written in it). Settings ▸ Languages sets the default pair, and a
folder can have its own (saved by folder path). When a folder opens without a pair of its own, DualSub reads the
language tags in its subtitle file names (and, for MKV files, the subtitle and audio track languages); if none is the
learning language but another language other than yours is there, a banner offers to switch that folder.

Everything specific to one language lives in a **language pack** (`Sources/DualSubPlayer/Languages/`): tokenizer,
dictionary, readings, level scale, Episode Prep word filters, grammar detectors, voice, subtitle clean-up and the
language-specific parts of the AI prompts. Japanese has a full pack. Any other language uses the generic pack:
Apple's tokenizer (and its tagger for content words and dictionary forms where macOS has one), no dictionary (the
lookup card points to Explain), no level scale, Apple's voice for the language, and the same AI features. Known
words, known grammar, My level and the lookup history are saved per learning language. See
[multi-language.md](multi-language.md).

## Features

- **Open any folder** (File ▸ Open Folder…, ⌘O, or drag a folder/video onto the window).
  Videos are listed in a sidebar; the last folder, last video and playback position per video are remembered.
- **Subtitle auto-detection** by filename: `<video>.<tag>.srt|ass|vtt`, where the tag is a two- or three-letter code
  or the English name of a language (`.ja`, `.jpn`, `.es`, `.spa`, `.en`, `.eng`, `.english` …); files in a language
  that is neither the learning language nor yours are ignored. Untagged `<video>.srt` is classified by its content.
  Embedded MKV text tracks (ASS/SSA/SRT/WebVTT) are offered as a fallback, and you can load any file per language.
- **MKV playback without bundled codecs**: a small built-in Matroska demuxer copies the H.264/HEVC video and
  AAC/AC-3 audio packets into an MP4 with `AVAssetWriter` (no re-encoding; ~1 s for a 150 MB episode),
  cached in `~/Library/Caches/DualSubPlayer/remux`, then played with AVPlayer. The next episode is prepared in the background.
  For other codecs it falls back to an installed `ffmpeg` (Homebrew) if present.
- **Own subtitle rendering**: the learning-language line on top, yours below in a smaller font. ASS tags are stripped; OP/ED
  song lyrics, romaji, signs/typesetting and titles are filtered by style name. Per-language show/hide, ±100 ms timing
  offsets and font sizes in the subtitle settings popover.
- **Word lookup**: the learning-language line is tokenized (NLTokenizer). Click a word → playback pauses and a card
  shows, for Japanese, the reading, part of speech and English meanings, with deinflection of verb/adjective conjugations
  (e.g. 忘れてた → 忘れる « -te iru « past). Drag across any characters, also across the line break of a
  two-line subtitle; double-click a word; triple-click for the whole subtitle; shift-click or ⇧← / ⇧→ to
  extend the selection; or type into the lookup field. Buttons to copy the line and to search jisho.org. Optional: pause when hovering the subtitles,
  look up on hover, furigana for the whole line.

## AI translation and grammar

- **Pronunciation:** 🔊 buttons on dictionary entries, Explain (the line and each bold word) and Vocab cards
  speak with the best installed Apple voice for the learning language (for Japanese the reading in kana, so kanji aren't misread); right-click for slow.
  Explain's *Play original* replays the line's audio from the episode and returns to where you were.
  Settings shows the voice in use and links to System Settings to download an Enhanced/Premium voice.
- **Lookup card** closes on a click outside it, Esc (even while typing in its search box) or when playback resumes.
- **Episode Prep (V, or the 📖 あ button)** has up to four tabs. *Key words* lists the words most worth learning (20 by default; change it in Settings or the panel's model menu) before you watch: the app
  scans every learning-language subtitle line for dictionary words (Japanese) or content words (other languages) (skipping grammar words, basics, names and words you
  marked *I know this*), then Claude (Sonnet) ranks them by importance to the episode and difficulty, with a
  short meaning, JLPT-style level, a spoiler-free note and real example lines (click one to jump there).
  Lists are saved per episode; *Regenerate* redoes one (the `--vocab` command line prints one as Markdown). Settings can prepare the next episode's
  list in the background.
  *Grammar* lists the grammar points (10 by default) that matter most for the episode's dialogue (casual contractions, rough /
  childish / dialect speech, conditionals, passive…) with meaning, register, how it's formed and 2–3 real lines with
  the pattern highlighted. A local pre-scan of ~40 patterns guides Claude; both lists are made in parallel (~15–20 s).
  Below them, *Every pattern in this episode* is built without AI: the dictionary's conjugation rules for every
  word (〜てる, 〜ちゃう, passive, causative, volitional…) plus a regex scan for particles and set phrases, with how
  many lines use each and example lines; *Explain* sends an example line to Explain (V brings you back).
  *All* lists every word the dictionary finds in the episode in order of first appearance (no AI, about a second),
  with a filter box; known words are dimmed. *Review* appears once you look something up: every word you clicked
  or dragged in this episode, with the line it was in (saved in `lookups.json`).
  *My level* (Settings ▸ Languages) goes into the AI prompts so they skip easier items; Beginner also shows basic
  words in *All*. Words get JLPT levels from `Resources/jlpt.tsv` (Jonathan Waller's lists, CC BY): *All* and the
  lookup card show N5–N1 tags, *All* hides words at or below your level (a checkbox shows them), and Key words skips them
  unless the episode has too few words left. Words not on the lists (names, rare or specialised words) stay untagged.
- **Side panel text size:** Explain and Episode Prep text defaults to 17 pt (every size in the panels scales with
  it). Change it in Settings ▸ Subtitles or with ⌘+ / ⌘− while a panel is open; ⌘0 resets.
- **Explain (G, or the ✨ button / right-click ▸ Explain Grammar)** asks Claude a plain question, the
  way you would in a chat: the line, a blank line, then "Explain this grammar" (with "Answer in <your language>" as
  the system prompt when your language isn't English). The free-form answer is shown as formatted Markdown
  (headings, lists, tables), with orange, speakable words in the learning language. The answer streams in as it's written (first words in about 1–3 s with Sonnet, the default;
  Haiku and Opus are in Settings) and stops with a message after 90 s. Answers are cached in
  `~/Library/Application Support/DualSubPlayer/explain`. Optional: prepare the explanation whenever you pause.
- **Translate with AI** (Subtitles menu) translates the whole learning-language track into your language, in chunks of 150 lines
  with the full script as context (3 chunks in parallel, cancellable), and saves `<video>.en.ai.srt` next to the
  video. That file becomes the default track for your language; the original stays selectable. It follows the
  learning-language timing offset.
- **Backend** (DualSub Player ▸ Settings): by default the app runs the Claude Code CLI (`claude -p`, no tools,
  from a temp folder, no user settings, MCP servers or CLAUDE.md) so requests use your Claude subscription. It
  finds `claude` on your PATH, or the copy that ships inside the Claude desktop app
  (`~/Library/Application Support/Claude/claude-code/<version>/…`), or a path you set in Settings. Alternatively choose the Anthropic API (billed per token): API key stored in the Keychain, else
  `ANTHROPIC_API_KEY`, else `ant auth login`.

## Copying

⌘C copies the selected words (or the current learning-language line). Drag across the characters to select a phrase,
across both rows if needed (it's looked up when you let go); right-click either line to copy one line or both.


## Shortcuts and tooltips

- Every shortcut is listed once, in `ShortcutGroup.all` (`Shortcuts.swift`). The ⌨ toolbar button, the **?** key
  and Help ▸ Keyboard Shortcuts show that list. The UI self-test sends each listed key through the key handler,
  so the list can't drift from what the keys do.
- Every button has a tooltip. SwiftUI's `.help` doesn't reach toolbar buttons, so `ToolbarTips` sets those on the
  AppKit toolbar items directly. `python3 scripts/check-tooltips.py` fails if any other control has no `.help`.

## Self-tests (development)

Run the debug build with `DUALSUB_OPEN=<video> DUALSUB_SELFTEST=<out.png>`; results go to `<out.png>.log`.
Add `DUALSUB_TEST_UI=1 DUALSUB_AI_MOCK=1` for the shortcuts and toolbar-tooltip checks, `DUALSUB_TEST_VOCAB=1`
for Episode Prep, and `DUALSUB_NO_ALIGN=1` to skip auto-alignment.
