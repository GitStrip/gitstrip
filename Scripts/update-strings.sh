#!/bin/bash
# Refreshes Localization/Localizable.xcstrings from the source code.
#
# The Swift compiler lists every localisable string it compiles (SwiftUI Text/Button/Label literals,
# String(localized:) and GitStripCore's loc("…")) when given -emit-localized-strings. This script
# builds GitStrip and GitStripCore that way and merges the result into the catalogue: new strings are
# added, existing translations are kept, and strings no longer in the code are marked stale.
#
# Translations: add them per key in Localization/Localizable.xcstrings (Xcode opens it directly) for
# the languages in LANGUAGES below; Scripts/build-app.sh compiles the catalogue into the app.
# The Info.plist permission texts are in Localization/InfoPlist.xcstrings.
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep in step with CFBundleLocalizations in Scripts/build-app.sh.
LANGUAGES=(en es pt-BR fr de it hi uk zh-Hans ja ko)

CATALOGUE="Localization/Localizable.xcstrings"
SCRATCH=".build/strings"
OUT="$SCRATCH/stringsdata"

# A separate build folder, so the extra compiler flags don't force the normal build to start again.
# Only files that are compiled write a .stringsdata, so everything but the downloaded packages is
# removed first and every file is compiled again.
mkdir -p "$SCRATCH"
find "$SCRATCH" -mindepth 1 -maxdepth 1 ! -name artifacts ! -name checkouts ! -name repositories \
    ! -name workspace-state.json -exec rm -rf {} +
mkdir -p "$OUT"
# Building the app compiles GitStripCore too. (File names are unique across the two targets, so
# their .stringsdata files cannot overwrite each other.)
swift build --scratch-path "$SCRATCH" --product GitStrip \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$PWD/$OUT" \
    > "$SCRATCH/build.log" 2>&1 || { cat "$SCRATCH/build.log" >&2; echo "Build failed" >&2; exit 1; }

shopt -s nullglob
files=("$OUT"/*.stringsdata)
if [[ ${#files[@]} -eq 0 ]]; then
    echo "No .stringsdata files were written" >&2
    exit 1
fi

if [[ ! -f "$CATALOGUE" ]]; then
    printf '{\n  "sourceLanguage" : "en",\n  "strings" : {\n\n  },\n  "version" : "1.0"\n}\n' > "$CATALOGUE"
fi
xcrun xcstringstool sync "$CATALOGUE" --stringsdata "${files[@]}"

count="$(python3 -I -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["strings"]))' "$CATALOGUE")"
echo "$CATALOGUE updated from ${#files[@]} source files: $count strings"
echo "Languages: ${LANGUAGES[*]}"
