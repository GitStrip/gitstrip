#!/bin/bash
# Regenerates the rule tables in docs/rules.md, and rules.json, from Sources/GitStripCore/Loopholes.swift and Heuristics.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product gitstrip-scan >/dev/null
rules="$(mktemp)"
.build/debug/gitstrip-scan --list-rules > "$rules"
python3 -I - "$rules" <<'PY'
import sys, re
rules = open(sys.argv[1]).read()
doc_path = "docs/rules.md"
readme = open(doc_path).read()
start, end = "<!-- RULES:START -->", "<!-- RULES:END -->"
if start not in readme or end not in readme:
    sys.exit(doc_path + " is missing the RULES markers")
before, rest = readme.split(start, 1)
_, after = rest.split(end, 1)
open(doc_path, "w").write(before + start + "\n" + rules.strip("\n") + "\n" + end + after)
print(doc_path + " rule tables updated")
PY
rm -f "$rules"
.build/debug/gitstrip-scan --list-rules-json > rules.json
echo "rules.json updated"
