#!/bin/bash
# Builds, signs, notarises and staples a GitStrip release, and writes the update feed.
#
#   [NOTARY_PROFILE=<keychain profile>] Scripts/release.sh [--skip-notarise] [--publish]   (default profile: notary-profile)
#
# --publish also creates the GitHub release v<version> in GitStrip/gitstrip (needs gh, signed in, and
# the version tag pushed), attaching the DMG, its SHA-256 and latest.json. The update feed reads
# .../releases/latest/download/latest.json, so a published release is what tells people about it.
# RELEASE_NOTES=<file> sets the release description; NOTES (one line) goes into latest.json.
#
# One-off set-up of the notarisation profile (an app-specific password from appleid.apple.com, or an
# App Store Connect API key) — the credentials stay in the keychain, never in this repository:
#   xcrun notarytool store-credentials "<profile>" --apple-id "<apple id>" --team-id 8J98MW6B64
#
# Output in dist/: GitStrip-<version>.dmg (signed, notarised, stapled), its SHA-256, appcast.xml (the
# Sparkle feed, SUFeedURL) and latest.json (the feed versions before 2.4.0 read, UpdateCheck.feedURL). DOWNLOAD_URL sets the page latest.json points to; it
# must start with https://github.com/GitStrip/ or GitStrip ignores the feed.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
DMG="dist/GitStrip-${VERSION}.dmg"
REPO="GitStrip/gitstrip"
DOWNLOAD_URL="${DOWNLOAD_URL:-https://github.com/${REPO}/releases/latest}"
SKIP_NOTARISE=0
PUBLISH=0
for arg in "$@"; do
    case "$arg" in
        --skip-notarise) SKIP_NOTARISE=1 ;;
        --publish) PUBLISH=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done
[[ "$DOWNLOAD_URL" == https://github.com/GitStrip/* ]] || { echo "DOWNLOAD_URL must start with https://github.com/GitStrip/ (GitStrip ignores other pages)." >&2; exit 1; }
if (( PUBLISH )); then
    (( SKIP_NOTARISE )) && { echo "A published release must be notarised: drop --skip-notarise." >&2; exit 1; }
    command -v gh >/dev/null || { echo "--publish needs the GitHub CLI (gh)." >&2; exit 1; }
    gh repo view "$REPO" >/dev/null 2>&1 || { echo "--publish: cannot see $REPO. Create it and push first." >&2; exit 1; }
    gh release view "v${VERSION}" --repo "$REPO" >/dev/null 2>&1 && { echo "Release v${VERSION} already exists: bump VERSION first." >&2; exit 1; }
fi

# Things to sort out before anything is published.
warn=0
if grep -q 'homepage = "\[' Sources/GitStripCore/Evidence.swift; then echo "WARNING: GitStripInfo.homepage is still a placeholder." >&2; warn=1; fi
if grep -q 'feedURL = "\[' Sources/GitStripCore/UpdateCheck.swift; then echo "WARNING: UpdateCheck.feedURL is still a placeholder: this release cannot tell people about the next one." >&2; warn=1; fi
CHECKED="$(sed -n 's/.*static let checked = "\(.*\)".*/\1/p' Sources/GitStripCore/ReportingContacts.swift)"
if [[ -n "$CHECKED" ]]; then
    checked_epoch="$(date -j -f "%d %B %Y" "1 $CHECKED" +%s 2>/dev/null || echo 0)"
    if (( $(date +%s) - checked_epoch > 300 * 24 * 3600 )); then
        echo "WARNING: reporting contacts were last checked $CHECKED. Run Scripts/check-contacts.sh and review them." >&2; warn=1
    fi
fi
(( warn )) && echo "Continuing anyway in 5 seconds (Ctrl-C to stop)…" >&2 && sleep 5

swift test
Scripts/build-app.sh
# -dvv lists the signing authorities (-dv does not).
SIGNATURE="$(codesign -dvv dist/GitStrip.app 2>&1)"
[[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]] || { echo "The app is not signed with a Developer ID: cannot release." >&2; exit 1; }

NOTARY_PROFILE="${NOTARY_PROFILE:-notary-profile}"   # District5's profile, shared with Secrets Manager

# Submits a file and fails unless Apple accepts it (notarytool can exit 0 with status Invalid).
notarise() {
    local out
    out="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)"
    echo "$out"
    if ! grep -q "status: Accepted" <<<"$out"; then
        local id; id="$(sed -n 's/^ *id: //p' <<<"$out" | head -1)"
        [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2
        echo "Notarisation of $(basename "$1") was not accepted." >&2
        exit 1
    fi
}

# Staple the app itself as well as the disk image, so it opens without a network check once copied
# out of the image (in Applications, say).
if (( ! SKIP_NOTARISE )); then
    APP_ZIP="$(mktemp -d)/GitStrip.zip"
    ditto -c -k --keepParent dist/GitStrip.app "$APP_ZIP"
    notarise "$APP_ZIP"
    rm -f "$APP_ZIP"
    xcrun stapler staple dist/GitStrip.app
    xcrun stapler validate dist/GitStrip.app
fi

# Disk image with an Applications shortcut.
STAGE="$(mktemp -d)"
cp -R dist/GitStrip.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "GitStrip ${VERSION}" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
IDENTITY="$(codesign -dvv dist/GitStrip.app 2>&1 | sed -n 's/^Authority=\(Developer ID Application:.*\)/\1/p' | head -1)"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

if (( ! SKIP_NOTARISE )); then
    notarise "$DMG"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "$SHA  $(basename "$DMG")" > "$DMG.sha256"
cat > dist/latest.json <<JSON
{"version": "${VERSION}", "url": "${DOWNLOAD_URL}", "notes": "${NOTES:-}", "published": "$(date +%Y-%m-%d)"}
JSON
python3 -c 'import json,sys; json.load(open("dist/latest.json"))' || { echo "dist/latest.json is not valid JSON (check NOTES for quotes)." >&2; exit 1; }

# Sparkle feed (2.4.0 and later install updates with Sparkle; older copies read latest.json). The DMG is
# signed with GitStrip's EdDSA key from the keychain (generate_keys --account gitstrip; never in the repo).
SIGN_UPDATE=".build/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$SIGN_UPDATE" ]] || swift package resolve >/dev/null
ED_SIGNATURE="$("$SIGN_UPDATE" --account gitstrip "$DMG")"
python3 Scripts/make-appcast.py "$VERSION" "$DMG" "$ED_SIGNATURE" "${RELEASE_NOTES:-}"

# A copy with a fixed name, so https://github.com/GitStrip/gitstrip/releases/latest/download/GitStrip.dmg
# (the website's download button) always gets the newest version.
cp "$DMG" dist/GitStrip.dmg

# Editor extensions, versioned with the app (see extensions/*/README.md).
EXTRA_ASSETS=()
VSIX="dist/gitstrip-vscode-${VERSION}.vsix"
(
    cd extensions/vscode
    npm ci --silent
    npm version "$VERSION" --no-git-tag-version --allow-same-version >/dev/null
    npm test --silent >/dev/null
    npx --no-install vsce package --no-dependencies -o "../../$VSIX" >/dev/null
)
(cd dist && shasum -a 256 "$(basename "$VSIX")" > "$(basename "$VSIX").sha256")
EXTRA_ASSETS+=("$VSIX" "$VSIX.sha256")
JB_ZIP="dist/gitstrip-jetbrains-${VERSION}.zip"
extensions/jetbrains/build-in-docker.sh "$VERSION" dist
(cd dist && shasum -a 256 "$(basename "$JB_ZIP")" > "$(basename "$JB_ZIP").sha256")
EXTRA_ASSETS+=("$JB_ZIP" "$JB_ZIP.sha256")
echo "Release ready: $DMG"
echo "SHA-256: $SHA"
(( SKIP_NOTARISE )) && echo "NOT notarised (--skip-notarise): Gatekeeper will block it on other Macs."
if (( PUBLISH )); then
    notes_args=(--generate-notes)
    [[ -n "${RELEASE_NOTES:-}" ]] && notes_args=(--notes-file "$RELEASE_NOTES")
    gh release create "v${VERSION}" --repo "$REPO" --title "GitStrip ${VERSION}" --verify-tag "${notes_args[@]}" \
        "$DMG" "$DMG.sha256" dist/GitStrip.dmg dist/latest.json dist/appcast.xml "${EXTRA_ASSETS[@]}"
    echo "Published: https://github.com/${REPO}/releases/tag/v${VERSION}"

    # uses: GitStrip/gitstrip@v<major> always runs the newest action of that major version.
    MAJOR="v${VERSION%%.*}"
    git tag -f "$MAJOR" "v${VERSION}" >/dev/null
    git push -f origin "refs/tags/$MAJOR" >/dev/null 2>&1 && echo "Moved $MAJOR to v${VERSION}"

    # Homebrew tap: brew install --cask gitstrip/tap/gitstrip
    TAP_DIR="$(mktemp -d)/homebrew-tap"
    if gh repo clone GitStrip/homebrew-tap "$TAP_DIR" -- -q 2>/dev/null; then
        sed -i '' -e "s/^  version \".*\"/  version \"${VERSION}\"/" -e "s/^  sha256 \".*\"/  sha256 \"${SHA}\"/" "$TAP_DIR/Casks/gitstrip.rb"
        git -C "$TAP_DIR" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -qam "GitStrip ${VERSION}" && git -C "$TAP_DIR" push -q && echo "Updated the Homebrew tap"
    else
        echo "WARNING: could not clone GitStrip/homebrew-tap; update Casks/gitstrip.rb by hand." >&2
    fi

    # Extension update feeds on the website, so extensions do not depend on where their code lives:
    #   https://gitstrip.github.io/jetbrains/updatePlugins.xml  (JetBrains custom plugin repository)
    #   https://gitstrip.github.io/vscode/latest.json           (read by the VS Code extension)
    SITE_DIR="$(mktemp -d)/site"
    if gh repo clone GitStrip/gitstrip.github.io "$SITE_DIR" -- -q 2>/dev/null; then
        mkdir -p "$SITE_DIR/static/jetbrains"
        extensions/jetbrains/make-update-xml.sh "$VERSION" 243 "$SITE_DIR/static/jetbrains/updatePlugins.xml"
        mkdir -p "$SITE_DIR/static/vscode"
        VSIX_SHA="$(cut -d' ' -f1 "$VSIX.sha256")"
        printf '{"version": "%s", "url": "https://github.com/%s/releases/download/v%s/%s", "sha256": "%s"}\n' \
            "$VERSION" "$REPO" "$VERSION" "$(basename "$VSIX")" "$VSIX_SHA" > "$SITE_DIR/static/vscode/latest.json"
        python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$SITE_DIR/static/vscode/latest.json"
        git -C "$SITE_DIR" add static/jetbrains/updatePlugins.xml static/vscode/latest.json
        git -C "$SITE_DIR" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" commit -qm "Extensions ${VERSION}" \
            && git -C "$SITE_DIR" push -q && echo "Updated the extension update feeds on the website"
    else
        echo "WARNING: could not clone GitStrip/gitstrip.github.io; update static/jetbrains/updatePlugins.xml and static/vscode/latest.json by hand." >&2
    fi
    echo "The Linux scanner is built and attached by the 'Linux scanner' workflow in a few minutes."
else
    echo "To publish: push tag v${VERSION} to ${REPO}, then run this again with --publish (or attach the DMG, its .sha256 and dist/latest.json to a GitHub release yourself)."
fi
