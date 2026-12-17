# DualSub Player: a dual-subtitle video player for Mac to learn Japanese

**Watch anime and Japanese TV with Japanese and English subtitles at the same time, and click any word to look it up.**
DualSub Player is a free, open-source macOS video player for learning Japanese through immersion: dual subtitles,
a built-in Japanese–English dictionary (JMdict) with JLPT levels, AI grammar explanations, and an Episode Prep list
of the words and grammar to learn before you watch.

> [!NOTE]
> **This is a vibe-coded personal project.** It was built almost entirely by prompting
> [Claude Code](https://claude.com/claude-code), for my own use. It works well for me, but it has not been
> reviewed or hardened the way a real product would be. Use at your own risk, and expect rough edges.

![DualSub Player demo: both subtitles, clicking a word to look it up, then Explain](https://github.com/LefanTan/dualsub-player/raw/gh-pages/assets/demo.gif)

**Website:** https://lefantan.github.io/dualsub-player/ · **Download:** [latest release](https://github.com/LefanTan/dualsub-player/releases/latest)

## Features

- **Dual subtitles**: Japanese on top, English below, each with its own size, timing offset and show/hide.
- **Click to look up**: click, drag or double-click any Japanese word for the reading and meanings from a built-in
  dictionary (JMdict), including conjugated forms (忘れてた → 忘れる).
- **Explain (AI)**: a side panel that breaks the current line down into a translation, a literal gloss and its grammar.
- **Episode Prep**: before an episode, the key words (20 by default) and grammar points (10) that matter most for it,
  picked by AI, with real lines from the episode that you can click to jump to. Plus, without AI: *All* lists every
  word in the episode in order, the Grammar tab lists every pattern found, and *Review* collects the words you looked
  up while watching. Words carry JLPT levels (N5–N1); set *My Japanese level* in Settings so easier words are skipped.
- **Pronunciation**: 🔊 buttons everywhere, using a natural Japanese voice (VOICEVOX, optional download) or Apple's voice,
  plus *Play original* to replay the line from the show itself.
- **Plays MKV files** without extra codecs (repackaged to MP4 on the fly, no re-encoding).
- **Finds subtitles automatically** next to each video, including subtitles embedded in MKV files, and
  **auto-aligns Japanese subtitle timing** to the audio.
- AI translation of a whole episode's subtitles, copy line / selection, furigana, playback position per video.

| Word lookup | Explain |
| --- | --- |
| ![Lookup card](docs/screenshots/lookup.png) | ![Explain panel](docs/screenshots/explain.png) |

| Episode Prep: vocab | Episode Prep: grammar |
| --- | --- |
| ![Episode vocab](docs/screenshots/vocab.png) | ![Episode grammar](docs/screenshots/grammar.png) |

## Requirements

- macOS 14 or later on Apple silicon
- Xcode command line tools (Swift 5.9+) and Python 3 to build
- **Optional, for the AI features** (Explain, Episode Prep, AI translation): either
  [Claude Code](https://claude.com/claude-code) signed in with a Claude subscription (the default; requests count
  toward your plan), or an Anthropic API key. Everything else works offline.

Videos and subtitles are **not included**. Bring your own.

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
2. Name subtitle files after the video, with a language tag:

   ```
   Episode 01.mkv
   Episode 01.ja.srt      ← Japanese (.ja / .jpn / .jp; .srt, .ass, .vtt)
   Episode 01.en.ass      ← English  (.en / .eng)
   ```

   Untagged `Episode 01.srt` files are classified by their content. Embedded MKV text tracks are used when there is no
   file, and you can load any subtitle file from the Subtitles menu.
3. Click a Japanese word to look it up. Press **G** to explain the line and **V** for Episode Prep.

### Keyboard

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ← / → | Back / forward 5 s |
| A / D | Previous / next subtitle line |
| S | Replay the current line |
| J / E | Show / hide Japanese / English |
| G | Explain the current line (AI) |
| V | Episode Prep: vocab and grammar (AI) |
| P | Hear the pronunciation |
| [ / ] | Japanese timing −/+ 100 ms (hold Shift for English) |
| F | Full screen |
| ⌘C | Copy the selection or current line |
| Esc | Close the lookup card or side panel |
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
