#!/bin/sh
# Builds, tests and checks the plugin in Docker (no local JDK needed) and copies the zip to <output-dir>.
#
#   ./build-in-docker.sh <version> <output-dir>
#   ./build-in-docker.sh 2.3.0 ~/Desktop/release      # → ~/Desktop/release/gitstrip-jetbrains-2.3.0.zip
#
# The sources are copied to a fresh temporary folder first (Docker Desktop cannot mount some external drives,
# and the build never writes into this folder). <version> applies to this build only: it is passed to Gradle as
# -PpluginVersion and no file is changed. Gradle's downloads are kept in the Docker volume
# "gitstrip-jetbrains-gradle", so repeat builds are quick. Set GITSTRIP_FIXTURES to a folder of extracted
# test fixtures to run the fixture tests too (mounted read-only).
set -eu

if [ $# -ne 2 ]; then
  echo "usage: $0 <version> <output-dir>" >&2
  exit 2
fi
version=$1
case $version in
  *[!0-9.]* | "" | .* | *. ) echo "version must look like 2.3.0" >&2; exit 2 ;;
esac

src=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)

work=$(mktemp -d "${TMPDIR:-/tmp}/gitstrip-jetbrains.XXXXXX")
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

rsync -a --exclude build/ --exclude .gradle/ --exclude .intellijPlatform/ --exclude .kotlin/ "$src/" "$work/src/"

set -- docker run --rm --platform linux/arm64 \
  -v "$work/src":/work -w /work \
  -v gitstrip-jetbrains-gradle:/gradle-home -e GRADLE_USER_HOME=/gradle-home
if [ -n "${GITSTRIP_FIXTURES:-}" ]; then
  set -- "$@" -v "$GITSTRIP_FIXTURES":/fixtures:ro -e GITSTRIP_FIXTURES=/fixtures
fi
"$@" eclipse-temurin:21-jdk \
  ./gradlew --no-daemon "-PpluginVersion=$version" test buildPlugin verifyPluginStructure

zip="$work/src/build/distributions/gitstrip-jetbrains-$version.zip"
if [ ! -f "$zip" ]; then
  echo "The build did not produce $(basename "$zip")" >&2
  exit 1
fi
cp "$zip" "$out/"
echo "Built $out/gitstrip-jetbrains-$version.zip"
