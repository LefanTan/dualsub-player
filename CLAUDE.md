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
- No copyrighted media in the repo: no anime frames, episodes or subtitles. Screenshots and the demo GIF come from
  the self-made demo clip.
- Third-party data keeps its license and credit in the README: JMdict (CC BY-SA 4.0), JLPT lists (Jonathan Waller,
  CC BY, via Open Anki JLPT Decks, MIT), VOICEVOX (voice terms, downloaded on demand, never bundled).
- Never commit secrets, API keys, personal paths or the owner's name/computer name.

## Rule: keep everything public in sync

Any change that affects anything public-facing (features, UI, keyboard shortcuts, settings, requirements, install
steps, licenses or credits) must update the public material **in the same commit**. Checklist:

- [ ] `README.md`: features, keyboard table, requirements, install, credits and licenses.
- [ ] `docs/how-it-works.md`: how the feature works.
- [ ] Screenshots in `docs/screenshots/` and `docs/demo.gif` if the UI looks different (regenerate from the demo clip
      with `DUALSUB_SCREENSHOTS=<dir>`), and `docs/social-preview.png` if the main screenshot changed.
- [ ] The landing page in `docs/` (once it exists): features, screenshots, install steps, credits.
- [ ] `ShortcutGroup.all` and the menus if a shortcut changed; tooltips for any new button.
- [ ] GitHub repo description and topics (`gh api repos/LefanTan/dualsub-player`, `.../topics`) if what the app is or
      does changed.
- [ ] `docs/multi-language.md` if Japanese-specific code moved or a language was added.
