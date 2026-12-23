#!/bin/bash
# Downloads gitstrip-scan for this runner and checks its SHA-256 (used by action.yml).
set -euo pipefail

if [[ -n "${SCANNER:-}" ]]; then
    [[ -x "$SCANNER" ]] || { echo "::error::scanner-path $SCANNER is not an executable file."; exit 2; }
    echo "scanner=$SCANNER" >> "$GITHUB_OUTPUT"
    exit 0
fi
[[ "$(uname -s)" == "Linux" ]] || { echo "::error::The GitStrip action runs on Linux runners (runs-on: ubuntu-latest)."; exit 2; }

case "$(uname -m)" in
    x86_64|amd64) ARCH=x86_64 ;;
    aarch64|arm64) ARCH=aarch64 ;;
    *) echo "::error::No GitStrip scanner for $(uname -m)."; exit 2 ;;
esac

# Pinned to a full version (uses: GitStrip/gitstrip@v2.4.0): use that release. Otherwise the latest.
VERSION="${WANTED:-}"
if [[ -z "$VERSION" && "${ACTION_REF:-}" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then VERSION="${BASH_REMATCH[1]}"; fi
VERSION="${VERSION#v}"
if [[ -n "$VERSION" ]]; then
    [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "::error::version must look like 2.4.0."; exit 2; }
    BASE="https://github.com/GitStrip/gitstrip/releases/download/v$VERSION"
else
    BASE="https://github.com/GitStrip/gitstrip/releases/latest/download"
fi

FILE="gitstrip-scan-linux-$ARCH.tar.gz"
DIR="$RUNNER_TEMP/gitstrip"
mkdir -p "$DIR"
curl -fsSL --proto '=https' --retry 3 -o "$DIR/$FILE" "$BASE/$FILE"
curl -fsSL --proto '=https' --retry 3 -o "$DIR/$FILE.sha256" "$BASE/$FILE.sha256"
(cd "$DIR" && sha256sum -c "$FILE.sha256")
tar -xzf "$DIR/$FILE" -C "$DIR"

# The scanner opens archives with bsdtar and repacks them with zip.
if ! command -v bsdtar >/dev/null || ! command -v zip >/dev/null; then
    sudo apt-get update -qq && sudo apt-get install -y -qq libarchive-tools zip >/dev/null
fi

"$DIR/gitstrip-scan" --list-rules-json >/dev/null
echo "scanner=$DIR/gitstrip-scan" >> "$GITHUB_OUTPUT"
