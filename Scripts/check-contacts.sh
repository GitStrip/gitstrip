#!/bin/bash
# Checks that every web address GitStrip shows people (police and fraud services, takedown pages,
# container tools, research sources) still answers. Run before each release and at least once a year,
# then update ReportingRegion.checked / Takedown.checked. A failure means "look at it by hand":
# some sites refuse automated requests (403) even though they work in a browser.
set -uo pipefail
cd "$(dirname "$0")/.."

urls="$(grep -ohE 'https://[A-Za-z0-9./?=_%:#&+-]+' \
    Sources/GitStripCore/ReportingContacts.swift Sources/GitStripCore/Takedown.swift \
    Sources/GitStripCore/Sandbox.swift Sources/GitStripCore/MacCheck.swift | sed 's/[.,)]*$//' | sort -u)"
fail=0
for u in $urls; do
    code="$(curl -s -o /dev/null -L --max-time 20 -A "Mozilla/5.0 (Macintosh) GitStrip-link-check" -w '%{http_code}' "$u")"
    if [[ "$code" =~ ^(2|3) ]]; then printf "  ok   %s  %s\n" "$code" "$u"; else printf "  FAIL %s  %s\n" "$code" "$u"; fail=1; fi
done
(( fail )) && echo "Some addresses need checking by hand." && exit 1
echo "All addresses answered."
