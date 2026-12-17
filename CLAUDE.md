# DualSub Player: project memory

A native macOS (14+) dual-subtitle video player for learning Japanese: Japanese + English subtitles together,
click-to-lookup (JMdict, JLPT levels), AI Explain and Episode Prep (Claude), pronunciation (VOICEVOX / Apple voices).
Swift package, SwiftUI + AppKit + AVFoundation. Vibe-coded with Claude Code; the README says so and must keep saying so.

## Build, install, run

- `swift build`: debug build (`.build/debug/DualSubPlayer`).
- `./scripts/build-app.sh`: release build, signs and installs `~/Applications/DualSub Player.app`.
- `python3 scripts/build-dict.py`: rebuilds `Resources/jmdict.sqlite` (git-ignored, ~50 MB; build-app.sh runs it if missing).
- `python3 scripts/build-jlpt.py <dir>`: rebuilds `Resources/jlpt.tsv` from the Open Anki JLPT CSVs.
- `swift scripts/make-social-preview.swift`: rebuilds `docs/social-preview.png`.

## Tests and checks

- `python3 scripts/check-tooltips.py`: every control has a `.help` tooltip. Must pass.
- Self-tests run the debug app on a video and log to `<png>.log`:
  `DUALSUB_NO_ALIGN=1 DUALSUB_OPEN=<video> DUALSUB_SELFTEST=<out.png> DUALSUB_SEEK=10 .build/debug/DualSubPlayer`
  (key, lookup-dismiss, speech, arrow, play-original regressions). Add one of:
  `DUALSUB_TEST_UI=1` (shortcuts + toolbar tooltips), `DUALSUB_TEST_PREP=1` (Episode Prep tabs, small pool),
  `DUALSUB_TEST_VOCAB=1`, `DUALSUB_TEST_VOICE=1`; `DUALSUB_AI_MOCK=1` avoids real AI calls (mock answers are never cached).
- Command line: `--coverage <video>` (All words / patterns, no AI), `--vocab <video> [--fresh]` (real AI, saves the list).
- Use a demo clip, not the owner's episodes, for self-tests: debug runs share caches in Application Support.

## Conventions

- Every button has a tooltip naming what it does and its shortcut, e.g. "Explain grammar (G)". Toolbar tooltips go
  through `ToolbarTips` in `Shortcuts.swift` (SwiftUI's `.help` doesn't reach toolbar items).
- `ShortcutGroup.all` in `Shortcuts.swift` is the single list of keyboard shortcuts; the shortcuts popover, the Help
  menu and the self-test read it. A new or changed key goes there too.
- No copyrighted media on `main`: no anime frames, episodes or subtitles. `docs/screenshots/` and
  `docs/social-preview.png` come from the self-made demo clip.
- Third-party data keeps its license and credit in the README: JMdict (CC BY-SA 4.0), JLPT lists (Jonathan Waller,
  CC BY, via Open Anki JLPT Decks, MIT), VOICEVOX (voice terms, downloaded on demand, never bundled).
- Never commit secrets, API keys, personal paths or the owner's name/computer name.

## Landing page and release

- The website (https://lefantan.github.io/dualsub-player/) lives on the orphan `gh-pages` branch: `index.html` (one
  file, inline CSS, no scripts or trackers), `assets/`, `robots.txt`, `sitemap.xml`. Its demo media (video, GIF,
  screenshots, `assets/social-preview.png`) are frames from a real episode and live **only** on `gh-pages`, never on
  `main`. To take them down, replace them and force-push `gh-pages` (or delete the branch); `main` is untouched.
  The README's demo GIF links to `https://github.com/LefanTan/dualsub-player/raw/gh-pages/assets/demo.gif`.
- No show names in any text on the site or README.
- Regenerate the demo: `DUALSUB_DEMO=<dir> DUALSUB_DEMO_T=<seconds> DUALSUB_DEMO_WORD=<word> DUALSUB_OPEN=<video>
  DUALSUB_SELFTEST=<dir>/x.png .build/debug/DualSubPlayer` writes frames and `concat.txt`; build `demo.mp4` (h264,
  ~1200 px) and `demo.gif` (≤3 MB: ~600 px, 3 fps, 80 colours) with ffmpeg's concat demuxer. Episode Prep shots come
  from `DUALSUB_TEST_PREP=1` (`<out>.vocab.png` …). Crop the sidebar off. Use early, spoiler-free scenes only.
- `swift scripts/make-social-preview.swift <screenshot> <out.png>` builds a 1280×640 share image.
- Pages needs the repo to be public (free plan); then enable it with source `gh-pages` `/`.
- Releases: `./scripts/build-app.sh`, then `ditto -c -k --keepParent "$HOME/Applications/DualSub Player.app"
  DualSub-Player.zip` and `gh release create vX.Y.Z DualSub-Player.zip` (keep the asset name: the site links to
  `releases/latest`). Notes list the features and the first-open "unidentified developer" steps.

## Rule: keep everything public in sync

Any change that affects anything public-facing (features, UI, keyboard shortcuts, settings, requirements, install
steps, licenses or credits) must update the public material **in the same commit**. Checklist:

- [ ] `README.md`: features, keyboard table, requirements, install, credits and licenses.
- [ ] `docs/how-it-works.md`: how the feature works.
- [ ] Screenshots in `docs/screenshots/` if the UI looks different (regenerate from the demo clip with
      `DUALSUB_SCREENSHOTS=<dir>`), and `docs/social-preview.png` if the main screenshot changed.
- [ ] The landing page on `gh-pages`: text (features, shortcuts, install steps, FAQ, credits) and its demo
      video/GIF/screenshots if the UI changed.
- [ ] A new GitHub Release if users should get the change.
- [ ] `ShortcutGroup.all` and the menus if a shortcut changed; tooltips for any new button.
- [ ] GitHub repo description and topics (`gh api repos/LefanTan/dualsub-player`, `.../topics`) if what the app is or
      does changed.
- [ ] `docs/multi-language.md` if Japanese-specific code moved or a language was added.
