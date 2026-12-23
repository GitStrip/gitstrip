#!/bin/sh
# Writes updatePlugins.xml, the custom plugin repository JetBrains IDEs read to find GitStrip updates.
# Host the result at https://gitstrip.github.io/jetbrains/updatePlugins.xml.
#
#   ./make-update-xml.sh <version> <since-build> [output-file]
#   ./make-update-xml.sh 2.3.0 243                      # writes ./updatePlugins.xml
#
# The plugin zip must be attached to the GitHub release v<version> of GitStrip/gitstrip as
# gitstrip-jetbrains-<version>.zip (what ./gradlew buildPlugin makes in build/distributions/).
set -eu

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: $0 <version> <since-build> [output-file]" >&2
  exit 2
fi
version=$1
since=$2
out=${3:-updatePlugins.xml}

case $version in
  *[!0-9.]* | "" | .* | *. ) echo "version must look like 2.3.0" >&2; exit 2 ;;
esac
case $since in
  *[!0-9.]* | "" ) echo "since-build must look like 243 or 243.12345" >&2; exit 2 ;;
esac

url="https://github.com/GitStrip/gitstrip/releases/download/v${version}/gitstrip-jetbrains-${version}.zip"

cat > "$out" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<plugins>
  <plugin id="com.district5.gitstrip" url="${url}" version="${version}">
    <idea-version since-build="${since}"/>
    <name>GitStrip</name>
    <description><![CDATA[Protection from fake job interview malware: warns, before you trust a project, if anything in it would run code by itself (git hooks, git settings, run configurations, Gradle or Maven import, npm install scripts, AI assistant settings). Warn only: it never deletes or blocks anything. No telemetry, no network.]]></description>
    <change-notes><![CDATA[See https://github.com/GitStrip/gitstrip/releases/tag/v${version}]]></change-notes>
    <vendor url="https://github.com/GitStrip">District5 Ltd</vendor>
  </plugin>
</plugins>
XML
echo "Wrote $out for GitStrip $version (since build $since): $url"
