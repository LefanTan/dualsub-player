# DualSub Player

A native macOS (Apple silicon, macOS 14+) video player for immersion learning of
Japanese: Japanese and English subtitles on screen at the same time, with
click-to-look-up words from a bundled JMdict dictionary.


## Features

- **Open any folder** (File ▸ Open Folder…, ⌘O, or drag a folder/video onto the window).
  Videos are listed in a sidebar; the last folder, last video and playback position per video are remembered.
- **Subtitle auto-detection** by filename: `<video>.ja.srt|ass|vtt` (also `.jpn`, `.jp`) and
  `<video>.en.*` (also `.eng`); untagged `<video>.srt` is classified by its content.
  Embedded MKV text tracks (ASS/SSA/SRT/WebVTT) are offered as a fallback, and you can load any file per language.
- **MKV playback without bundled codecs**: a small built-in Matroska demuxer copies the H.264/HEVC video and
  AAC/AC-3 audio packets into an MP4 with `AVAssetWriter` (no re-encoding; ~1 s for a 150 MB episode),
  cached in `~/Library/Caches/DualSubPlayer/remux`, then played with AVPlayer. The next episode is prepared in the background.
  For other codecs it falls back to an installed `ffmpeg` (Homebrew) if present.
- **Own subtitle rendering**: Japanese line on top, English below in a smaller font. ASS tags are stripped; OP/ED
  song lyrics, romaji, signs/typesetting and titles are filtered by style name. Per-language show/hide, ±100 ms timing
  offsets and font sizes in the subtitle settings popover.
- **Word lookup**: the Japanese line is tokenized (NLTokenizer). Click a word → playback pauses and a card shows the
  reading, part of speech and English meanings, with deinflection of verb/adjective conjugations
  (e.g. 忘れてた → 忘れる « -te iru « past). Shift-click to extend the selection to a phrase, or type into the
  lookup field. Buttons to copy the line and to search jisho.org. Optional: pause when hovering the subtitles,
  look up on hover, furigana for the whole line.

## Keyboard

| Key | Action |
| --- | --- |
| Space | play / pause |
| ← / → | seek −5 s / +5 s |
| A / D | previous / next subtitle line |
| S | replay current line |
| J / E | toggle Japanese / English |
| F | fullscreen |
| Esc | close lookup |
| ⌘[ ⌘] / ⇧⌘[ ⇧⌘] | Japanese / English timing −/+100 ms |

## Building

Requires the Xcode command line tools (Swift 5.9+) and Python 3.

```bash
./scripts/build-app.sh          # builds dist/DualSub Player.app and installs it to ~/Applications
```

The dictionary (`Resources/jmdict.sqlite`, ~50 MB) is not in git: `scripts/build-dict.py` downloads the
latest JMdict English release from [jmdict-simplified](https://github.com/scriptin/jmdict-simplified) and converts it;
`build-app.sh` runs it automatically when the file is missing.

Developer helpers (run the binary directly):

```bash
.build/release/DualSubPlayer --lookup 食べられなかった
.build/release/DualSubPlayer --subs path/to/file.ass
.build/release/DualSubPlayer --remux in.mkv out.mp4
```

## Licenses

JMdict is the property of the Electronic Dictionary Research and Development Group and is used under the
[CC BY-SA 4.0](https://www.edrdg.org/edrdg/licence.html) licence.
