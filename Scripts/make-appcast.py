#!/usr/bin/env python3
"""Writes dist/appcast.xml, the Sparkle update feed attached to each GitHub release.

    Scripts/make-appcast.py <version> <dmg> <sign_update output> [release-notes.md]

<sign_update output> is what Sparkle's sign_update prints for the DMG:
    sparkle:edSignature="…" length="…"
The release notes (Markdown) are turned into simple HTML for Sparkle's update window.
"""
import html
import re
import sys
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

REPO = "GitStrip/gitstrip"


def inline(text: str) -> str:
    out = html.escape(text, quote=False)
    out = re.sub(r"`([^`]+)`", r"<code>\1</code>", out)
    out = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", out)
    # Links only to https addresses; anything else stays as plain text.
    out = re.sub(r"\[([^\]]+)\]\((https://[^)\s\"]+)\)", r'<a href="\2">\1</a>', out)
    return out


def markdown_to_html(md: str) -> str:
    lines, parts, in_list = md.splitlines(), [], False
    for line in lines:
        stripped = line.strip()
        if stripped.startswith(("- ", "* ")):
            if not in_list:
                parts.append("<ul>")
                in_list = True
            parts.append(f"<li>{inline(stripped[2:])}</li>")
            continue
        if in_list:
            parts.append("</ul>")
            in_list = False
        if not stripped:
            continue
        heading = re.match(r"(#{1,6})\s+(.*)", stripped)
        if heading:
            level = min(len(heading.group(1)) + 1, 4)
            parts.append(f"<h{level}>{inline(heading.group(2))}</h{level}>")
        else:
            parts.append(f"<p>{inline(stripped)}</p>")
    if in_list:
        parts.append("</ul>")
    return "\n".join(parts)


def main() -> None:
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    version, dmg, signature = sys.argv[1], Path(sys.argv[2]), sys.argv[3].strip()
    notes_file = Path(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4] else None
    ed = re.search(r'sparkle:edSignature="([A-Za-z0-9+/=]+)"', signature)
    length = re.search(r'length="(\d+)"', signature)
    if not ed or not length:
        sys.exit(f"Unexpected sign_update output: {signature!r}")
    if not re.fullmatch(r"\d+(\.\d+){1,3}", version):
        sys.exit(f"Unexpected version: {version!r}")
    notes = markdown_to_html(notes_file.read_text()) if notes_file else f"<p>GitStrip {version}.</p>"
    url = f"https://github.com/{REPO}/releases/download/v{version}/{dmg.name}"
    page = f"https://github.com/{REPO}/releases/tag/v{version}"
    pub = format_datetime(datetime.now(timezone.utc))
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>GitStrip</title>
    <link>https://github.com/{REPO}</link>
    <description>GitStrip updates</description>
    <language>en-gb</language>
    <item>
      <title>GitStrip {version}</title>
      <pubDate>{pub}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>{page}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[
{notes.replace("]]>", "]]&gt;")}
      ]]></description>
      <enclosure url="{url}" type="application/octet-stream" sparkle:edSignature="{ed.group(1)}" length="{length.group(1)}"/>
    </item>
  </channel>
</rss>
"""
    Path("dist/appcast.xml").write_text(xml)
    print("Wrote dist/appcast.xml")


if __name__ == "__main__":
    main()
