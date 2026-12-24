#!/bin/bash
# Builds GitStrip.app (Apple silicon) into ./dist.
#
#   Scripts/build-app.sh            sign with the Developer ID identity in the keychain (hardened runtime),
#                                   or ad hoc if there is none
#   Scripts/build-app.sh --adhoc    always sign ad hoc (runs only on this Mac)
#
# SIGN_IDENTITY overrides the identity, e.g. SIGN_IDENTITY="Developer ID Application: District5 Ltd (8J98MW6B64)".
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="com.district5.gitstrip"
APP="dist/GitStrip.app"
VERSION="$(tr -d '[:space:]' < VERSION)"

# The app reports its version from GitStripInfo.version: the two must agree.
CODE_VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/GitStripCore/Evidence.swift)"
if [[ "$VERSION" != "$CODE_VERSION" ]]; then
    echo "VERSION ($VERSION) and GitStripInfo.version ($CODE_VERSION) differ. Update both." >&2
    exit 1
fi

IDENTITY="${SIGN_IDENTITY:-}"
if [[ "${1:-}" != "--adhoc" && -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
fi
[[ "${1:-}" == "--adhoc" ]] && IDENTITY=""

swift build -c release --arch arm64 --product GitStrip
swift build -c release --arch arm64 --product gitstrip-scan
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

# The built-in sandbox's helper is its own package (it needs macOS 26 and Apple's Containerization framework).
swift build -c release --arch arm64 --package-path VMHelper --product gitstrip-vm
VM_BIN="$(swift build -c release --arch arm64 --package-path VMHelper --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/GitStrip" "$APP/Contents/MacOS/GitStrip"
# The command-line scanner ships inside the app: ln -s /Applications/GitStrip.app/Contents/MacOS/gitstrip-scan /usr/local/bin/
cp "$BIN/gitstrip-scan" "$APP/Contents/MacOS/gitstrip-scan"

# Sparkle installs updates. GitStrip is not sandboxed, so Sparkle's XPC services are not needed (its
# documentation says to remove them in that case): less code shipped and signed.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"
# The public half of GitStrip's update signing key. The private half is in the release Mac's keychain
# (generate_keys --account gitstrip) and is never stored in the repository.
SPARKLE_PUBLIC_KEY="jT0fbp6GMe/qOVDv2Me4vbdUZqAdwoP1G56kV6BMWPk="

# Icon
ICONSET="$(mktemp -d)/GitStrip.iconset"
swift Scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/GitStrip.icns"
rm -rf "$(dirname "$ICONSET")"

cp "$VM_BIN/gitstrip-vm" "$APP/Contents/Helpers/gitstrip-vm"

# Translations. Localization/Localizable.xcstrings (refreshed by Scripts/update-strings.sh) holds the app's
# text and Localization/InfoPlist.xcstrings the permission prompts; each becomes <lang>.lproj/*.strings.
# Unfinished translations (any state other than "translated", or empty) are left out, so a missing one
# falls back to English rather than showing a blank.
LANGUAGES=(en es pt-BR fr de it hi uk zh-Hans ja ko)   # keep in step with Scripts/update-strings.sh
LOC_TMP="$(mktemp -d)"
for catalogue in Localization/Localizable.xcstrings Localization/InfoPlist.xcstrings; do
    python3 -I - "$catalogue" "$LOC_TMP/$(basename "$catalogue")" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
source = doc.get("sourceLanguage", "en")

def units(node):
    if isinstance(node, dict):
        if "stringUnit" in node:
            yield node["stringUnit"]
        for value in node.values():
            yield from units(value)
    elif isinstance(node, list):
        for value in node:
            yield from units(value)

for entry in doc.get("strings", {}).values():
    locs = entry.get("localizations", {})
    for lang in list(locs):
        if lang == source:
            continue
        found = list(units(locs[lang]))
        if not found or any(u.get("state") != "translated" or not u.get("value") for u in found):
            del locs[lang]
json.dump(doc, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PY
    xcrun xcstringstool compile "$LOC_TMP/$(basename "$catalogue")" --output-directory "$APP/Contents/Resources" >/dev/null
done
rm -rf "$LOC_TMP"
for lang in "${LANGUAGES[@]}"; do mkdir -p "$APP/Contents/Resources/$lang.lproj"; done
# The English permission texts in Info.plist come from the same catalogue.
infoplist_en() {
    python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["strings"][sys.argv[2]]["localizations"]["en"]["stringUnit"]["value"])' \
        Localization/InfoPlist.xcstrings "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}
DOWNLOADS_USAGE="$(infoplist_en NSDownloadsFolderUsageDescription)"
DESKTOP_USAGE="$(infoplist_en NSDesktopFolderUsageDescription)"
DOCUMENTS_USAGE="$(infoplist_en NSDocumentsFolderUsageDescription)"
COPYRIGHT="$(infoplist_en NSHumanReadableCopyright)"
LOCALIZATIONS_XML="$(printf '<string>%s</string>' "${LANGUAGES[@]}")"

cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
# Atkinson Hyperlegible (SIL Open Font Licence) for headings, as on the website.
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/*.woff2 "$APP/Contents/Resources/Fonts/"
# The helper includes open source packages whose licences ask for their notices to travel with it.
NOTICES="$APP/Contents/Resources/ThirdPartyNotices.txt"
{
    echo "GitStrip includes the following open source software: Sparkle (updates), the Atkinson Hyperlegible typeface and, in its built-in sandbox helper (Contents/Helpers/gitstrip-vm), the packages listed below."
    echo "The Linux kernel it uses is not included: it is downloaded from the Kata Containers project on first use."
    for dir in VMHelper/.build/checkouts/*/; do
        name="$(basename "$dir")"
        for file in "$dir"LICENSE* "$dir"LICENCE* "$dir"COPYING* "$dir"NOTICE*; do
            [[ -f "$file" ]] || continue
            printf '\n\n==== %s: %s ====\n\n' "$name" "$(basename "$file")"
            cat "$file"
        done
    done
    printf '\n\n==== Sparkle (Contents/Frameworks/Sparkle.framework): LICENSE ====\n\n'
    cat .build/artifacts/sparkle/Sparkle/LICENSE
    printf '\n\n==== Atkinson Hyperlegible (Contents/Resources/Fonts): OFL ====\n\n'
    cat Resources/Fonts/OFL.txt
} > "$NOTICES"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>GitStrip</string>
    <key>CFBundleDisplayName</key><string>GitStrip</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>GitStrip</string>
    <key>CFBundleIconFile</key><string>GitStrip</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSArchitecturePriority</key><array><string>arm64</string></array>
    <key>LSRequiresNativeExecution</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>SUFeedURL</key><string>https://github.com/GitStrip/gitstrip/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key><string>${SPARKLE_PUBLIC_KEY}</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUScheduledCheckInterval</key><integer>86400</integer>
    <key>SUEnableSystemProfiling</key><false/>
    <key>SUVerifyUpdateBeforeExtraction</key><true/>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array>${LOCALIZATIONS_XML}</array>
    <key>CFBundleAllowMixedLocalizations</key><true/>
    <key>NSHumanReadableCopyright</key><string>${COPYRIGHT}</string>
    <key>NSDownloadsFolderUsageDescription</key><string>${DOWNLOADS_USAGE}</string>
    <key>NSDesktopFolderUsageDescription</key><string>${DESKTOP_USAGE}</string>
    <key>NSDocumentsFolderUsageDescription</key><string>${DOCUMENTS_USAGE}</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key><dict><key>default</key><string>Check with GitStrip</string></dict>
            <key>NSMessage</key><string>checkWithGitStrip</string>
            <key>NSPortName</key><string>GitStrip</string>
            <key>NSRequiredContext</key><dict/>
            <key>NSSendFileTypes</key><array><string>public.folder</string><string>public.archive</string><string>public.data</string></array>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Archive</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.zip-archive</string>
                <string>public.tar-archive</string>
                <string>org.gnu.gnu-zip-archive</string>
                <string>org.gnu.gnu-zip-tar-archive</string>
                <string>public.bzip2-archive</string>
                <string>public.tar-bzip2-archive</string>
                <string>org.tukaani.xz-archive</string>
                <string>org.tukaani.tar-xz-archive</string>
                <string>org.7-zip.7-zip-archive</string>
                <string>com.rarlab.rar-archive</string>
                <string>public.archive</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Folder</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>public.folder</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

if [[ -n "$IDENTITY" ]]; then
    # Hardened runtime and a secure timestamp: both are required for notarisation. The app itself needs no
    # entitlements (it is not sandboxed: it must read Downloads and run bsdtar). Only the built-in sandbox's
    # helper has one, to start virtual machines.
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/MacOS/gitstrip-scan"
    # Sparkle's parts, innermost first (its documented order).
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/Versions/B/Autoupdate"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE/Versions/B/Updater.app"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPARKLE"
    codesign --force --options runtime --timestamp --entitlements VMHelper/gitstrip-vm.entitlements \
        --sign "$IDENTITY" "$APP/Contents/Helpers/gitstrip-vm"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
    codesign --verify --strict --deep --verbose=1 "$APP"
    echo "Built $APP ($VERSION), signed by $IDENTITY"
else
    codesign --force --sign - "$APP/Contents/MacOS/gitstrip-scan"
    codesign --force --sign - "$SPARKLE/Versions/B/Autoupdate"
    codesign --force --sign - "$SPARKLE/Versions/B/Updater.app"
    codesign --force --sign - "$SPARKLE"
    codesign --force --sign - --entitlements VMHelper/gitstrip-vm.entitlements "$APP/Contents/Helpers/gitstrip-vm"
    codesign --force --sign - "$APP"
    echo "Built $APP ($VERSION), signed ad hoc (runs on this Mac only)"
fi
