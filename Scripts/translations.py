#!/usr/bin/env python3
"""Checks and merges app translations.

    Scripts/translations.py check <lang>     # validate Localization/translations/<lang>.json
    Scripts/translations.py merge <lang>...  # validate, then write into the .xcstrings catalogues
    Scripts/translations.py missing <lang>   # list catalogue keys the file does not translate yet

A translation file is JSON:
    {"Localizable": {"<English key>": "<translation>", ...},
     "InfoPlist":   {"<key>": "<translation>", ...}}
A value may instead be a plural map for a key with one number in it, using the CLDR categories
the language has (zero, one, two, few, many, other; "other" is required):
    "%lld finding(s)": {"one": "%lld hallazgo", "other": "%lld hallazgos"}

Rules checked: every key exists in the catalogue; every value is non-empty; each value uses the
same format specifiers as the key (%@, %lld, %d, %f…, in any order; positional %1$@ is fine);
no value contains a raw newline the key lacks.
"""
import json
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOC = ROOT / "Localization"
LANGS = ["es", "pt-BR", "fr", "de", "it", "hi", "uk", "zh-Hans", "ja", "ko"]
CATALOGUES = {"Localizable": LOC / "Localizable.xcstrings", "InfoPlist": LOC / "InfoPlist.xcstrings"}
SPEC = re.compile(r"%(?:(\d+)\$)?[-+#0 ']*\d*(?:\.\d+)?(lld|llu|ld|lu|hhd|hd|d|i|u|x|X|o|f|e|g|@|c|s|%)")
PLURAL_CATEGORIES = {"zero", "one", "two", "few", "many", "other"}


def specifiers(text: str) -> Counter:
    kinds = Counter()
    for match in SPEC.finditer(text):
        kind = match.group(2)
        if kind == "%":
            continue
        kinds[{"i": "d", "lld": "lld", "ld": "lld", "d": "lld"}.get(kind, kind)] += 1
    return kinds


def load(lang: str) -> dict:
    path = LOC / "translations" / f"{lang}.json"
    if not path.exists():
        sys.exit(f"{path} does not exist")
    return json.loads(path.read_text(encoding="utf-8"))


def check(lang: str) -> list[str]:
    if lang not in LANGS:
        return [f"unknown language {lang}; expected one of {', '.join(LANGS)}"]
    data, problems = load(lang), []
    for table, path in CATALOGUES.items():
        keys = json.loads(path.read_text(encoding="utf-8"))["strings"]
        for key, value in data.get(table, {}).items():
            where = f"{table}: {key[:70]!r}"
            if key not in keys:
                problems.append(f"{where}: not in the catalogue")
                continue
            values = value.values() if isinstance(value, dict) else [value]
            if isinstance(value, dict):
                if not set(value) <= PLURAL_CATEGORIES or "other" not in value:
                    problems.append(f"{where}: plural map needs 'other' and only CLDR categories")
                if sum(specifiers(key).values()) != 1:
                    problems.append(f"{where}: plural forms are only for keys with exactly one placeholder")
            for v in values:
                if not isinstance(v, str) or not v.strip():
                    problems.append(f"{where}: empty or not text")
                    continue
                if specifiers(v) != specifiers(key):
                    problems.append(f"{where}: placeholders {dict(specifiers(v))} differ from {dict(specifiers(key))}")
                if "\n" in v and "\n" not in key:
                    problems.append(f"{where}: has a line break the English does not")
    return problems


def missing(lang: str) -> list[str]:
    data, out = load(lang), []
    for table, path in CATALOGUES.items():
        keys = json.loads(path.read_text(encoding="utf-8"))["strings"]
        done = data.get(table, {})
        out += [f"{table}\t{k}" for k, v in keys.items() if k not in done and v.get("shouldTranslate", True) and k.strip()]
    return out


def merge(lang: str) -> None:
    data = load(lang)
    for table, path in CATALOGUES.items():
        catalogue = json.loads(path.read_text(encoding="utf-8"))
        for key, value in data.get(table, {}).items():
            entry = catalogue["strings"].setdefault(key, {})
            locs = entry.setdefault("localizations", {})
            if isinstance(value, dict):
                locs[lang] = {"variations": {"plural": {
                    cat: {"stringUnit": {"state": "translated", "value": text}} for cat, text in value.items()}}}
            else:
                locs[lang] = {"stringUnit": {"state": "translated", "value": value}}
        path.write_text(json.dumps(catalogue, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def main() -> None:
    if len(sys.argv) < 3 or sys.argv[1] not in {"check", "merge", "missing"}:
        sys.exit(__doc__)
    command, langs = sys.argv[1], sys.argv[2:]
    if command == "missing":
        print("\n".join(missing(langs[0])))
        return
    failed = False
    for lang in langs:
        problems = check(lang)
        for p in problems[:200]:
            print(f"{lang}: {p}")
        if problems:
            failed = True
            print(f"{lang}: {len(problems)} problem(s)")
        else:
            data = load(lang)
            total = sum(len(t) for t in data.values())
            print(f"{lang}: OK ({total} strings, {len(missing(lang))} still missing)")
            if command == "merge":
                merge(lang)
                print(f"{lang}: merged")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
