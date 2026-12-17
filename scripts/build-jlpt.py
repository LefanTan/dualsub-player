#!/usr/bin/env python3
"""Builds Resources/jlpt.tsv (word<TAB>reading<TAB>level) from the Open Anki JLPT lists.

Source: https://github.com/jamsinclair/open-anki-jlpt-decks (src/n1.csv … n5.csv), MIT, based on
Jonathan Waller's JLPT lists (tanos.co.uk, CC BY). A word in several lists gets the easiest level.
Usage: python3 scripts/build-jlpt.py <dir with n1.csv … n5.csv>
"""
import csv, pathlib, re, sys

src = pathlib.Path(sys.argv[1])
out = pathlib.Path(__file__).resolve().parent.parent / "Resources" / "jlpt.tsv"
best = {}
for n in (1, 2, 3, 4, 5):
    with open(src / f"n{n}.csv", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            readings = [r.strip() for r in re.split(r"[;,、・]", row["reading"]) if r.strip()]
            for w in [w.strip() for w in re.split(r"[;,、・]", row["expression"]) if w.strip()]:
                w = re.sub(r"[（(].*?[）)]", "", w).strip("〜~ ")
                if not w:
                    continue
                key = (w, readings[0] if readings else "")
                best[key] = max(best.get(key, 0), n)   # N5 = 5 is easiest
lines = [f"{w}\t{r}\t{n}" for (w, r), n in sorted(best.items())]
out.write_text("# JLPT vocabulary levels (5 = N5 … 1 = N1). From Jonathan Waller's JLPT lists (tanos.co.uk, CC BY)\n"
               "# via github.com/jamsinclair/open-anki-jlpt-decks (MIT). Built by scripts/build-jlpt.py.\n" + "\n".join(lines) + "\n",
               encoding="utf-8")
print("Wrote", out, len(lines), "entries")
