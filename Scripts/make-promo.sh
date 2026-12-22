#!/bin/bash
# Regenerates the promotional material from its sources, using headless Google Chrome:
#   docs/media/gitstrip-hero.svg  →  docs/media/gitstrip-social.png  (1280×640, GitHub's social preview size)
#   docs/promo/overview.html      →  docs/GitStrip-overview.pdf      (two A4 pages)
# Chrome runs with a throwaway profile, so nothing from your own browser is used.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$CHROME" ]] || { echo "Google Chrome not found (set CHROME to its executable)." >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ROOT="$(pwd)"

cat > "$WORK/hero.html" <<HTML
<!doctype html><html><head><style>html,body{margin:0;padding:0;background:#0A1628}img{display:block}</style></head>
<body><img src="file://$ROOT/docs/media/gitstrip-hero.svg" width="1280" height="640"></body></html>
HTML

chrome() {
    "$CHROME" --headless=new --user-data-dir="$WORK/profile" --disable-gpu --hide-scrollbars \
        --allow-file-access-from-files --no-first-run --no-default-browser-check "$@" 2>/dev/null
}

chrome --force-device-scale-factor=1 --window-size=1280,640 --screenshot="$ROOT/docs/media/gitstrip-social.png" "file://$WORK/hero.html"
chrome --no-pdf-header-footer --print-to-pdf="$ROOT/docs/GitStrip-overview.pdf" "file://$ROOT/docs/promo/overview.html"

echo "Wrote docs/media/gitstrip-social.png and docs/GitStrip-overview.pdf"
