# Languages: how DualSub stays language-neutral

DualSub works with any pair of languages. This page describes the architecture and how to add a language pack.

## Two roles

- **Learning language**: the top subtitle line, the one you click, look up, explain and prepare.
- **Your language** (the support language): the bottom line, and the language translations and explanations are
  written in.

In code these are `SubLang.learn` and `SubLang.support`. Their raw values are still `"ja"` and `"en"` because older
saved settings (offsets, sources) use them; they are role names, not languages. The current pair comes from
`Languages.learning` / `Languages.support`: the open folder's own pair (`Languages.folderPair`, saved per folder path
in `folderLanguages`), else the app default (`learningLanguage` / `supportLanguage`, Settings ▸ Languages).

## Language packs

Everything specific to one language is behind `protocol LanguagePack` (`Sources/DualSubPlayer/Languages/Language.swift`):

| Part | What it does | Japanese pack | Generic pack (any other language) |
| --- | --- | --- | --- |
| `looksLike`, `isLearningChar` | Untagged subtitle detection, which characters are clickable | kana/kanji share | `NLLanguageRecognizer`, letters |
| `cleanSubtitle` | Clean-up of the learning-language line | inline readings like 奴(やつ) removed | none |
| `tokenize` | Clickable words | JMdict longest match + deinflection | `NLTokenizer` |
| `dictionary` | Lookup card | JMdict (bundled) | none: the card points to Explain |
| `reading`, `readingName` | Line above the subtitle | furigana | none |
| `level`, `levelScaleName`, `learnerLevels` | Levels and *My level* | JLPT N5–N1 | Beginner … Advanced (for the AI only) |
| `vocabCandidates` | Episode Prep word pool, *All* tab | dictionary words, basic-word and grammar filters | content words and dictionary forms via `NLTagger` where macOS has a model, else words of 4+ letters |
| `grammarPatterns`, `grammarPreScan` | *Patterns* tab, hints for the grammar list | ~40 regex detectors | none (the AI reads the script) |
| `hasNaturalVoice`, `preferredVoices`, `sampleSentence` | Pronunciation | VOICEVOX, Kyoko / Otoya | best installed Apple voice for the language |
| `promptValues` | Slots in the shared AI prompts | registers, JLPT levels, grammar examples | generic wording, CEFR levels |
| `dataDescription` | Settings ▸ Languages | dictionary size and sources | "AI only" |

`Languages.all` is the registry of language names, file/track tags and voice locales. `Languages.pack` returns the
pack for the current learning language.

## AI prompts

Every prompt (translate, Explain, Episode Prep words and grammar) is a template filled by `Prompts.fill`: `{LEARN}`,
`{SUPPORT}`, `{LEVEL}`, `{N}` and the pack's slots (`{REGISTERS}`, `{GRAMMAR_ORDER}`, `{READING}`, `{LEVELS}` …, see
`Prompts.defaults`). A pack's `NOTES` value is appended to every prompt. AI caches include the language pair, except
for Japanese → English, so older caches stay valid.

## Saved per language

Known words (`knownWords.<code>`), known grammar (`knownGrammar.<code>`), My level (`learnerLevel.<code>`) and the
lookup history (`lookups.<code>.json`) are keyed by the learning language. Data from before languages were
configurable was Japanese and is copied to the `.ja` keys on first launch (`Languages.migrate()`).

## Adding a language pack

1. Create `Languages/<Language>/<Language>Pack.swift` with a type that conforms to `LanguagePack`, and return it from
   `Languages.pack(for:)`.
2. Put its data (dictionary, level lists) behind a download on first use rather than in the app bundle, and list its
   license in the README.
3. Run the self-tests against the new pack and Japanese (see CLAUDE.md), and `--baseline` before/after on Japanese
   episodes to prove nothing changed there.

Ideas for next packs:

- **Spanish**: a Wiktionary-derived dictionary (for example from kaikki.org, CC BY-SA), lemmatisation, CEFR levels.
- **Mandarin**: [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cedict) (CC BY-SA), pinyin as the reading,
  HSK levels; simplified or traditional characters follow the subtitle file.
