#!/usr/bin/env python3
"""Fails if a SwiftUI control in Sources/ has no .help("…") tooltip.

A control (Button, Toggle, Picker, Slider, SpeakButton) counts as covered when `.help(` appears before the
next control starts (or within 16 lines). Menu items (the menu bar in App.swift, Menu { } and .contextMenu blocks) are
skipped: menus show their titles, not tooltips.
Run: python3 scripts/check-tooltips.py
"""
import re, sys, pathlib

CONTROL = re.compile(r'(?<![\w.])(Button|Toggle|Picker|Slider|Stepper|SettingsLink)\s*[({]')
root = pathlib.Path(__file__).resolve().parent.parent / "Sources" / "DualSubPlayer"
missing = []
for f in sorted(root.rglob("*.swift")):
    if f.name in ("App.swift", "SelfTest.swift"):
        continue
    lines = f.read_text().splitlines()
    menu_depth = None  # brace depth at which a .contextMenu block opened
    depth = 0
    for i, line in enumerate(lines):
        code = line.split("//")[0]
        is_menu = ".contextMenu" in code or re.search(r'(?<![\w.])Menu\s*\{', code)
        if menu_depth is None and is_menu:
            menu_depth = depth
        depth += code.count("{") - code.count("}")
        if menu_depth is not None:
            if depth <= menu_depth and i > 0 and not is_menu:
                menu_depth = None
            else:
                continue
        if "struct " in code or "func " in code:
            continue
        m = CONTROL.search(code)
        if not m:
            continue
        window = []
        for j in range(i, min(i + 16, len(lines))):
            seg = lines[j] if j > i else code[m.start():]
            if j > i and CONTROL.search(seg.split("//")[0]):
                break
            window.append(seg)
        if not any(".help(" in w for w in window):
            missing.append(f"{f.name}:{i + 1}: {line.strip()[:90]}")

if missing:
    print(f"{len(missing)} control(s) without a tooltip:")
    print("\n".join(missing))
    sys.exit(1)
print("All controls have a tooltip.")
