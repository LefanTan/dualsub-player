#!/usr/bin/env python3
"""Download JMdict (English) from the jmdict-simplified GitHub releases and
convert it into a compact SQLite database used by DualSub Player.

Usage: python3 scripts/build-dict.py [path/to/jmdict-eng-*.json] [out.sqlite]
Without a JSON path, the latest release is downloaded into build/jmdict/.
"""
import io, json, os, sqlite3, sys, urllib.request, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def download():
    api = "https://api.github.com/repos/scriptin/jmdict-simplified/releases/latest"
    rel = json.load(urllib.request.urlopen(api))
    asset = next(a for a in rel["assets"]
                 if a["name"].startswith("jmdict-eng-") and a["name"].endswith(".json.zip")
                 and "common" not in a["name"])
    print("Downloading", asset["name"])
    data = urllib.request.urlopen(asset["browser_download_url"]).read()
    z = zipfile.ZipFile(io.BytesIO(data))
    name = z.namelist()[0]
    out = os.path.join(ROOT, "build", "jmdict")
    os.makedirs(out, exist_ok=True)
    z.extract(name, out)
    return os.path.join(out, name)

def main():
    src = sys.argv[1] if len(sys.argv) > 1 else download()
    dst = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "Resources", "jmdict.sqlite")
    d = json.load(open(src, encoding="utf-8"))
    if os.path.exists(dst):
        os.remove(dst)
    db = sqlite3.connect(dst)
    db.executescript("""
        PRAGMA page_size=4096;
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE entry(id INTEGER PRIMARY KEY, kanji TEXT, kana TEXT, pos TEXT, senses TEXT, common INTEGER);
        CREATE TABLE lookup(key TEXT NOT NULL, entry INTEGER NOT NULL, kana INTEGER NOT NULL);
    """)
    db.execute("INSERT INTO meta VALUES('version', ?)", (d.get("version", ""),))
    db.execute("INSERT INTO meta VALUES('dictDate', ?)", (d.get("dictDate", ""),))
    entries, keys = [], []
    for w in d["words"]:
        eid = int(w["id"])
        kanji = [k["text"] for k in w["kanji"]]
        kana = [k["text"] for k in w["kana"]]
        common = any(k.get("common") for k in w["kanji"]) or any(k.get("common") for k in w["kana"])
        senses, pos_all = [], []
        last_pos = []
        for s in w["sense"]:
            pos = s["partOfSpeech"] or last_pos
            last_pos = pos
            for p in pos:
                if p not in pos_all:
                    pos_all.append(p)
            sense = {"p": pos, "g": [g["text"] for g in s["gloss"] if g.get("lang", "eng") == "eng"]}
            if s.get("misc"): sense["m"] = s["misc"]
            if s.get("info"): sense["i"] = s["info"]
            if s.get("appliesToKanji") and s["appliesToKanji"] != ["*"]: sense["k"] = s["appliesToKanji"]
            if s.get("appliesToKana") and s["appliesToKana"] != ["*"]: sense["r"] = s["appliesToKana"]
            senses.append(sense)
        entries.append((eid, "\t".join(kanji), "\t".join(kana), " ".join(pos_all),
                        json.dumps(senses, ensure_ascii=False, separators=(",", ":")), 1 if common else 0))
        for k in kanji: keys.append((k, eid, 0))
        for k in kana: keys.append((k, eid, 1))
    db.executemany("INSERT INTO entry VALUES(?,?,?,?,?,?)", entries)
    db.executemany("INSERT INTO lookup VALUES(?,?,?)", keys)
    db.execute("CREATE INDEX lookup_key ON lookup(key)")
    db.execute("INSERT INTO meta VALUES('tags', ?)", (json.dumps(d.get("tags", {}), ensure_ascii=False),))
    db.commit()
    db.execute("VACUUM")
    db.close()
    print("Wrote", dst, os.path.getsize(dst) // 1024 // 1024, "MB,", len(entries), "entries")

if __name__ == "__main__":
    main()
