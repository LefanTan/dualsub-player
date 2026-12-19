# DualSub Player: a dual-subtitle video player for Mac to learn languages from shows

**Watch shows with subtitles in the language you're learning and in your own language at the same time, and click any
word to look it up.** DualSub Player is a free, open-source macOS video player for learning a language through
immersion: dual subtitles, AI grammar explanations, and an Episode Prep list of the words and grammar to learn before
you watch. It works with any language pair; **Japanese** has the deepest support so far (a built-in Japanese–English
dictionary from JMdict, JLPT levels, furigana and natural VOICEVOX voices), and other languages run on AI and Apple's
voices.

**You bring the videos and find the subtitles yourself.** DualSub doesn't include, stream or download any videos or
subtitle files; it plays the ones on your Mac (see [Using it](#using-it)).

> [!NOTE]
> **This is a vibe-coded personal project.** It was built almost entirely by prompting
> [Claude Code](https://claude.com/claude-code), for my own use. It works well for me, but it has not been
> reviewed or hardened the way a real product would be. Use at your own risk, and expect rough edges.

![DualSub Player demo: both subtitles, clicking a word to look it up, then Explain](https://github.com/LefanTan/dualsub-player/raw/gh-pages/assets/demo.gif)

**Website:** https://lefantan.github.io/dualsub-player/ · **Download:** [latest release](https://github.com/LefanTan/dualsub-player/releases/latest)

## Features

- **Any language pair**: choose the language you're learning and your own language in Settings ▸ Languages; a folder
  can have its own pair, and DualSub offers one when a folder's subtitles are in another language.
- **Dual subtitles**: the learning language on top, yours below, each with its own size, timing offset and show/hide.
- **Click to look up**: click, drag or double-click any word. For Japanese: the reading and meanings from a built-in
  dictionary (JMdict), including conjugated forms (忘れてた → 忘れる). For other languages, Explain covers it.
- **Explain (AI)**: asks Claude to "Explain this grammar" for the current line and shows the answer in a side panel.
- **Episode Prep**: before an episode, the key words (20 by default) and grammar points (10) that matter most for it,
  picked by AI, with real lines from the episode that you can click to jump to. Plus, without AI: *All* lists every
  word in the episode in order, the Grammar tab lists every pattern found, and *Review* collects the words you looked
  up while watching. Japanese words carry JLPT levels (N5–N1); set *My level* in Settings ▸ Languages so easier words
  are skipped.
- **Pronunciation**: 🔊 buttons everywhere, using Apple's voice for the language (for Japanese, optionally a natural
  VOICEVOX voice),
  plus *Play original* to replay the line from the show itself.
- **Plays MKV files** without extra codecs (repackaged to MP4 on the fly, no re-encoding).
- **Finds subtitles automatically** next to each video, including subtitles embedded in MKV files, and
  **auto-aligns the learning-language subtitle timing** to the audio.
- AI translation of a whole episode's subtitles, copy line / selection, furigana, playback position per video.
- **Known words** per language: mark words as known and they stay out of future lists; search, import and export
  them in Settings.

| Word lookup | Explain |
| --- | --- |
| ![Lookup card](docs/screenshots/lookup.png) | ![Explain panel](docs/screenshots/explain.png) |

| Episode Prep: vocab | Episode Prep: grammar |
| --- | --- |
| ![Episode vocab](docs/screenshots/vocab.png) | ![Episode grammar](docs/screenshots/grammar.png) |

| Settings: languages |
| --- |
| ![Settings, Languages tab](docs/screenshots/settings-languages.png) |

## Requirements

- macOS 14 or later on Apple silicon
- Xcode command line tools (Swift 5.9+) and Python 3 to build
- **Optional, for the AI features** (Explain, Episode Prep, AI translation): either
  [Claude Code](https://claude.com/claude-code) signed in with a Claude subscription (the default; requests count
  toward your plan), or an Anthropic API key. Everything else works offline.

Videos and subtitles are **not included**, and the app doesn't download them: bring your own videos and find the
subtitle files yourself.

## Install

**Download:** get `DualSub-Player.zip` from the [latest release](https://github.com/LefanTan/dualsub-player/releases/latest),
unzip it and move *DualSub Player* to Applications. It isn't signed by Apple, so the first time macOS says it can't
check the developer: right-click the app and choose **Open**, or go to System Settings ▸ Privacy & Security and click
**Open Anyway**.

**Or build it yourself:**

```bash
git clone https://github.com/LefanTan/dualsub-player.git
cd dualsub-player
./scripts/build-app.sh      # builds "DualSub Player.app" and installs it to ~/Applications
```

The first build downloads JMdict and builds the dictionary (about 50 MB, not stored in git).

## Using it

1. **File ▸ Open Folder…** (⌘O), or drag a folder or video onto the window.
2. Find subtitle files for each episode, in the language you're learning and in yours (many MKV files already contain
   subtitle tracks, which are used automatically). Save them next to the video, named after it with a language tag
   (two- or three-letter codes or the English name):

   ```
   Episode 01.mkv
   Episode 01.ja.srt      ← the language you're learning (.ja / .jpn, .es / .spa, .zh / .chi …; .srt, .ass, .vtt)
   Episode 01.en.ass      ← your language (.en / .eng …)
   ```

   Untagged `Episode 01.srt` files are classified by their content. Embedded MKV text tracks are used when there is no
   file, and you can load any subtitle file from the Subtitles menu. If a folder's subtitles are in a language other
   than the one you're learning, a banner offers to switch that folder.
3. Click a word to look it up. Press **G** to explain the line and **V** for Episode Prep.

### Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ← / → | Back / forward 5 s |
| A / D | Previous / next subtitle line |
| S | Replay the current line |
| J / E | Show / hide the learning-language / your-language line |
| G | Explain the current line (AI) |
| V | Episode Prep: vocab and grammar (AI) |
| P | Hear the pronunciation |
| [ / ] | Learning-language timing −/+ 100 ms (hold Shift for your language) |
| F | Full screen |
| ⌘C | Copy the selection or current line |
| Esc | Close the lookup card or side panel |
| ⌘+ / ⌘− | Bigger / smaller text in Explain and Episode Prep (⌘0 resets; also in Settings ▸ Subtitles) |
| ? | Show all shortcuts (also the ⌨ toolbar button and Help ▸ Keyboard Shortcuts) |

Hover over any button to see what it does and its shortcut.

More detail on how things work is in [docs/how-it-works.md](docs/how-it-works.md).

## License

The app's own code is under the [MIT License](LICENSE). The dictionary data and the optional voices are not part of
that grant: they keep their own licenses, listed below.

## Credits and licenses

- **JMdict**: the dictionary data is the property of the
  [Electronic Dictionary Research and Development Group](https://www.edrdg.org/) and is used in conformance with the
  Group's [licence](https://www.edrdg.org/edrdg/licence.html) (CC BY-SA 4.0). It is converted from
  [jmdict-simplified](https://github.com/scriptin/jmdict-simplified).
- **VOICEVOX** (optional download, not bundled): [VOICEVOX CORE](https://github.com/VOICEVOX/voicevox_core) (MIT) with
  ONNX Runtime and the [Open JTalk](https://open-jtalk.sourceforge.net/) dictionary (modified BSD).
  Voices: **VOICEVOX:No.7** (non-commercial use with credit) and **VOICEVOX:玄野武宏** (free with credit). See the
  [voice terms](https://github.com/VOICEVOX/voicevox_vvm).
- **JLPT levels**: vocabulary lists by [Jonathan Waller](http://www.tanos.co.uk/jlpt/) (CC BY), via
  [Open Anki JLPT Decks](https://github.com/jamsinclair/open-anki-jlpt-decks) (MIT); converted to `Resources/jlpt.tsv`
  by `scripts/build-jlpt.py`.
- AI features use [Claude](https://www.anthropic.com/claude) through Claude Code or the Anthropic API.
- Screenshots use a demo clip and a dialogue written for this README (no third-party video).
