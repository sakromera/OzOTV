#!/usr/bin/env python3
"""Builds the Android string tables from the Apple apps' Localization.swift plus Android-only strings.

Only keys the Android app uses are written. Fails if any key is missing a translation.
Android-only strings live in OzOTVAndroid/l10n/android_strings.json as {"English": {"ar": "...", ...}}.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
ANDROID = ROOT / "OzOTVAndroid"
LANGUAGES = {"arabic": "ar", "french": "fr", "spanish": "es", "german": "de", "turkish": "tr"}
STRING = r'"((?:[^"\\]|\\.)*)"'


def unescape(text):
    return json.loads(f'"{text}"')


def apple_tables():
    source = (ROOT / "OzOTV/Localization.swift").read_text(encoding="utf-8")
    source = source[source.index("static let tables"):]
    tables = {}
    for name, code in LANGUAGES.items():
        body = source[source.index(f"        .{name}: ["):]
        body = body[:body.index("\n        ]")]
        tables[code] = {
            unescape(k): unescape(v) for k, v in re.findall(rf"^\s*{STRING}:\s*{STRING},?\s*$", body, re.M)
        }
    return tables


def used_keys():
    keys = set()
    for path in (ANDROID / "app/src/main/java").rglob("*.kt"):
        text = path.read_text(encoding="utf-8")
        for pattern in (rf"\btr\(\s*{STRING}", rf"L10n\.text\(\s*{STRING}", rf"CardAction\(\s*{STRING}", rf"/\* l10n \*/ {STRING}"):
            keys.update(unescape(k.replace("\\$", "$")) for k in re.findall(pattern, text))
        # Display names declared on enum constants, e.g. LIVE("Live TV").
        for first, second in re.findall(rf"^\s+[A-Z_]+\({STRING}(?:, {STRING})?\)[,;]?$", text, re.M):
            keys.update(unescape(k) for k in (first, second) if k)
    return keys


def main():
    apple = apple_tables()
    extra = json.loads((ANDROID / "l10n/android_strings.json").read_text(encoding="utf-8"))
    keys = used_keys()
    missing = {}
    for code in LANGUAGES.values():
        table = {}
        for key in sorted(keys):
            value = extra.get(key, {}).get(code) or apple[code].get(key)
            if value is None:
                missing.setdefault(key, []).append(code)
            elif sorted(re.findall(r"\{\d\}", key)) != sorted(re.findall(r"\{\d\}", value)):
                sys.exit(f"Placeholders differ for {code}: {key!r} -> {value!r}")
            else:
                table[key] = value
        out = ANDROID / f"app/src/main/assets/l10n/{code}.json"
        out.write_text(json.dumps(table, ensure_ascii=False, indent=0, sort_keys=True) + "\n", encoding="utf-8")
    print(f"{len(keys)} keys, {len(missing)} missing a translation")
    for key in sorted(missing):
        print("MISSING", json.dumps(key, ensure_ascii=False))
    unused = sorted(set(extra) - keys)
    if unused:
        print("UNUSED", unused)
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
