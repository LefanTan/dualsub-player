# Supporting more languages (notes)

DualSub Player is Japanese-only today. These notes list where Japanese is built in and sketch how Spanish, Mandarin
or another language could be added later. Nothing here is implemented yet.

## Where Japanese is built in

| Area | Where | What's Japanese-specific |
| --- | --- | --- |
| Subtitle language tags | `Subtitles.swift`: `SubLang`, `jaCodes` / `enCodes` | Only two languages, `ja` (the one you learn) and `en` (the one you know). Filename tags, MKV track languages and the remuxer's audio pick all read these lists. |
| Untagged subtitle detection | `Subtitles.swift` | Decides "Japanese" by the share of kana/kanji characters. Also converts halfwidth katakana. |
| Word splitting | `Dictionary.swift`: `JMDict.tokenize` / `scan` | Longest-match lookup against the dictionary. That works for Japanese and Chinese (no spaces), not for Spanish. |
| Conjugations | `Dictionary.swift`: deinflection rules | Japanese verb and adjective endings only. |
| Dictionary | `JMdict` SQLite (`jmdict.sqlite`) | Japanese–English only; entries have kanji / kana forms. |
| Readings | furigana above the line, `reading` on lookups | Kana readings for kanji. |
| Pronunciation | `Speech.swift` (`ja-JP` voices), `Voicevox.swift` | Apple's Japanese voices; VOICEVOX is Japanese-only. |
| Timing auto-align | `Aligner.swift` | Aligns the learning-language track to the audio (not language-specific, but named "Japanese"). |
| AI prompts | `AIFeatures.swift` (translate, Explain), `Vocab.swift`, `Grammar.swift` | Say "Japanese teacher", assume JLPT N5–N4, and Grammar pre-scans ~40 Japanese patterns with regexes. |
| Vocab candidates | `Vocab.swift` | Kana / kanji filters, a basic-word stoplist, speaker-label stripping like （男性）. |
| Levels | Vocab / Grammar results | JLPT N5–N1. |
| UI text | toolbar JA / EN, menus, messages | "Japanese" / "English" in labels. |

## A possible shape

Replace the fixed `ja` / `en` pair with a target language (learned) and a native language (known, usually English),
and give each target language a small bundle:

```swift
protocol LearningLanguage {
    var code: String { get }                 // "ja", "zh", "es"
    var name: String { get }                 // "Japanese"
    var shortLabel: String { get }           // "JA" for the toolbar
    var fileTags: Set<String> { get }        // ["ja", "jpn", "jp", …] for subtitles and MKV tracks
    func looksLike(_ text: String) -> Bool   // for untagged subtitle files
    func tokenize(_ line: String) -> [Token] // longest-match (ja, zh) or whitespace + punctuation (es)
    func lookup(_ term: String) -> [DictResult]
    func reading(for word: String) -> String?   // kana, pinyin, or nil
    var readingName: String? { get }        // "furigana", "pinyin"
    var speechLocale: String { get }         // "ja-JP", "zh-CN", "es-ES"
    var levelScale: [String] { get }         // JLPT N5…N1, HSK 1…6, CEFR A1…C2
    var teacherPrompt: String { get }        // the language-specific part of the AI prompts
}
```

What each language would need:

- **Mandarin**: [CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cedict) (CC BY-SA) as the dictionary, with
  pinyin as the reading shown above the line; the longest-match tokenizer already fits; no conjugation; simplified and
  traditional forms; HSK levels; Apple's `zh-CN` / `zh-TW` voices.
- **Spanish**: a Wiktionary-derived dictionary (for example from kaikki.org, CC BY-SA); split on spaces and
  punctuation; lemmatise verb forms (Apple's NaturalLanguage framework can lemmatise Spanish); no reading line;
  CEFR levels; `es-ES` / `es-MX` voices.

## Suggested order

1. Turn `SubLang` into target / native and move the tag lists, labels and speech locale into the language bundle.
2. Make the dictionary and tokenizer pluggable behind the protocol, keeping JMdict as the Japanese one.
3. Parameterise the AI prompts (language name, level scale, examples). Keep the Japanese grammar pre-scan as a
   Japanese-only extra.
4. Add Mandarin first: its tokenizer is the same kind as Japanese, so it tests the abstraction with the least new code.
