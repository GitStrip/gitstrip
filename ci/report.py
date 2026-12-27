#!/usr/bin/env python3
"""Turns gitstrip-scan's JSON result into a job summary, file annotations and step outputs.

    report.py <report.json> <fail-on> <scanned path>

Every string in the report comes from the repository being scanned, so it is untrusted: it is
escaped for workflow commands (so a crafted file name cannot inject one) and for Markdown/HTML.
"""
import html
import json
import os
import re
import sys
import unicodedata

RISKS = ["info", "caution", "high", "critical"]
LABELS = {"critical": "Critical", "high": "High risk", "caution": "Caution", "info": "Info"}


def command_data(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def command_property(text: str) -> str:
    return command_data(text).replace(":", "%3A").replace(",", "%2C")


HIDDEN = {"Cc", "Cf", "Zl", "Zp", "Co", "Cs", "Cn"}


def visible(text: str) -> str:
    """Control and invisible characters (line breaks, direction overrides, zero-width marks) shown
    as \\u{...}, so a crafted file name cannot make the summary read as something else."""
    return "".join(f"\\u{{{ord(c):X}}}" if unicodedata.category(c) in HIDDEN else c for c in text)


# Markdown punctuation that could style, link or mention: written as character references.
MARKDOWN = {c: f"&#{ord(c)};" for c in "|`[]*_~\\!:@#()"}


def cell(text: str) -> str:
    """Safe inside a Markdown table cell: HTML-escaped, one line, no Markdown styling, links,
    mentions or autolinks, hidden characters shown."""
    text = visible(text)
    return "".join(MARKDOWN.get(c) or html.escape(c, quote=True) for c in text).replace("www.", "www&#46;")


def pre(text: str) -> str:
    """Safe inside <pre>: HTML-escaped, one line, hidden characters shown."""
    return html.escape(visible(text), quote=True)


def relative_file(candidate, workspace):
    """candidate relative to the workspace, or None if it is outside it. The folder is resolved, not
    the file itself: a finding that is a link is shown on the link."""
    real = os.path.join(os.path.realpath(os.path.dirname(candidate)), os.path.basename(candidate))
    rel = os.path.relpath(real, os.path.realpath(workspace))
    return None if rel.startswith("..") else rel


def file_in_folder(base, folder, f):
    """For a finding about a folder (.vscode, .idea…), the file inside it that holds the first flagged
    line, and that line in the file. GitHub can only annotate files. The excerpt shows each file under
    a "───── path ─────" header, and indicator lines count lines of the excerpt."""
    excerpt = (f.get("excerpt") or "").split("\n")
    headers = [(i + 1, m.group(1)) for i, text in enumerate(excerpt)
               if (m := re.fullmatch(r"───── (.+) ─────", text))]
    flagged = sorted({n for i in f.get("indicators", []) for n in i.get("lines", [])})
    prefix = os.path.normpath(f.get("path", "")) + os.sep
    for line in flagged[:1] or [None]:
        before = [h for h in headers if line is None or h[0] < line]
        if not before:
            break
        start, path = before[-1] if line is not None else before[0]
        candidate = os.path.normpath(os.path.join(base, path))
        inside = os.path.normpath(path).startswith(prefix)
        if inside and os.path.isfile(candidate) and not os.path.islink(candidate):
            return candidate, (line - start if line is not None else None)
    for root, dirs, files in os.walk(folder):  # no usable excerpt: the folder's first file
        dirs.sort()
        for name in sorted(files):
            candidate = os.path.join(root, name)
            if os.path.isfile(candidate) and not os.path.islink(candidate):
                return candidate, None
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(root, d))]
    return None, None


def workspace_file(base, workspace, f):
    """The file to annotate, relative to the workspace, and the line in it to use (None to take the
    finding's own first flagged line, False for no line)."""
    if not base or f.get("container"):
        return None, None
    candidate = os.path.normpath(os.path.join(base, f.get("path", "")))
    if f.get("kind") == "gitHistory" or os.path.basename(candidate).lower() == ".git":
        return None, None  # git's own files mean nothing as an annotation; the summary explains these
    if os.path.isdir(candidate) and not os.path.islink(candidate):
        inner, line = file_in_folder(base, candidate, f)
        rel = relative_file(inner, workspace) if inner else None
        return (rel, line if line and line > 0 else False) if rel else (None, None)
    if not os.path.isfile(candidate):
        return None, None
    return relative_file(candidate, workspace), None


def main() -> None:
    report_path, fail_on, scanned = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(report_path, encoding="utf-8") as f:
        report = json.load(f)
    threshold = RISKS.index(fail_on)
    findings = report.get("findings", [])
    failing = [f for f in findings if RISKS.index(f.get("risk", "info")) >= threshold]
    workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
    base = scanned if os.path.isdir(scanned) else None

    allow_file = os.environ.get("ALLOW_DISPLAY", "") or ".github/gitstrip-allow"
    allowed = report.get("allowed") or []
    allow_list = report.get("allowList")

    for f in failing[:50]:
        title = f"{f.get('title', f.get('rule', 'finding'))} ({LABELS.get(f.get('risk'), f.get('risk'))})"
        if f.get("changedSinceAllowed"):
            title = f"Changed since it was allowed: {title}"
        message = f"{f.get('summary', '')} Runs when: {f.get('trigger', '')}"
        props = [f"title={command_property(title)}"]
        rel, line = workspace_file(base, workspace, f)
        if rel:
            props.insert(0, f"file={command_property(rel)}")
            lines = sorted({n for i in f.get("indicators", []) for n in i.get("lines", [])})
            if line is None and lines:
                line = lines[0]
            if line:
                props.insert(1, f"line={line}")
        level = "error" if f.get("action") == "remove" or f.get("risk") == "critical" else "warning"
        print(f"::{level} {','.join(props)}::{command_data(message)}")

    # Allowed findings are shown on the file too, so a pull request that allows something new says so.
    for f in allowed[:50]:
        props = [f"title={command_property('Allowed by ' + allow_file + ': ' + f.get('title', f.get('rule', 'finding')))}"]
        rel, _ = workspace_file(base, workspace, f)
        if rel:
            props.insert(0, f"file={command_property(rel)}")
        print(f"::notice {','.join(props)}::{command_data(f.get('summary', ''))}")
    if allow_list:
        for problem in allow_list.get("problems", []):
            props = [f"file={command_property(allow_file)}"]
            head = problem.split(":", 1)[0]
            if head.startswith("line ") and head[5:].isdigit():
                props.append(f"line={head[5:]}")
            print(f"::warning {','.join(props)}::{command_data('This line was ignored: ' + problem)}")

    lines = ["## GitStrip", ""]
    counts = report.get("counts", {})
    allowed_note = f" {len(allowed)} allowed by {allow_file}." if allowed else ""
    if not findings:
        lines.append(f"No hooks, auto-run settings or hidden code found in {report.get('scannedFiles', 0)} files.{allowed_note}")
    else:
        lines.append(f"{len(failing)} finding(s) at **{LABELS[fail_on]}** or above "
                     f"(critical {counts.get('critical', 0)}, high {counts.get('high', 0)}, caution {counts.get('caution', 0)}), "
                     f"in {report.get('scannedFiles', 0)} files.{allowed_note}")
        lines += ["", "| Risk | What | Where | Runs when |", "| --- | --- | --- | --- |"]
        ordered = sorted(findings, key=lambda f: -RISKS.index(f.get("risk", "info")))
        for f in ordered[:100]:
            where = f.get("path", "")
            if f.get("container"):
                where = f"{f['container']} ▸ {where}"
            what = cell(f.get('title', ''))
            if re.fullmatch(r"[a-z0-9-]+", f.get("rule") or ""):  # each rule has a page on the website
                what = f"[{what}](https://gitstrip.github.io/rules/{f['rule']}/)"
            if f.get("changedSinceAllowed"):
                what += " (<strong>changed since it was allowed</strong>)"
            lines.append(f"| {LABELS.get(f.get('risk'), '')} | {what} | {cell(where)} | {cell(f.get('trigger', ''))} |")
        if len(findings) > 100:
            lines.append(f"| | …and {len(findings) - 100} more | | |")
        lines += ["", "GitStrip only reads files; nothing was run. Every rule, with how to check for it by hand: "
                  "https://gitstrip.github.io/rules/"]
        pasteable = [f["allowLine"] for f in failing if f.get("allowLine")]
        unpinnable = [f for f in failing if not f.get("allowLine") and f.get("allowNote")]
        if pasteable or unpinnable:
            lines += ["", "<details><summary>Trusting one of these</summary>", "",
                      f"If you have read a file and trust it as it is now, add its line to <code>{html.escape(allow_file)}</code> "
                      "in this repository. Each line holds a fingerprint of the file's contents: if the file changes, "
                      "GitStrip flags it again. Read the file first: never add a line only to make this check pass.",
                      ""]
            if pasteable:
                lines += ["<pre>" + "\n".join(pre(t) for t in pasteable[:100]) + "</pre>"]
            for f in unpinnable[:50]:
                where = f.get("path", "")
                if f.get("container"):
                    where = f"{f['container']} ▸ {where}"
                lines += ["", f"- {cell(where)}: {cell(f.get('allowNote', ''))}"]
            lines += ["</details>"]
    if allowed:
        lines += ["", f"### Allowed by {cell(allow_file)} ({len(allowed)})", "",
                  "| Risk | What | Where |", "| --- | --- | --- |"]
        for f in allowed[:100]:
            where = f.get("path", "")
            if f.get("container"):
                where = f"{f['container']} ▸ {where}"
            lines.append(f"| {LABELS.get(f.get('risk'), '')} | {cell(f.get('title', ''))} | {cell(where)} |")
    if allow_list and (allow_list.get("unused") or allow_list.get("problems")):
        lines += ["", f"Lines in {cell(allow_file)} that did nothing:", ""]
        lines += [f"- {cell(t)}: matched no finding (the file is gone or no longer flagged)" for t in allow_list.get("unused", [])[:50]]
        lines += [f"- {cell(t)} (ignored)" for t in allow_list.get("problems", [])[:50]]
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as out:
            out.write("\n".join(lines) + "\n")
    else:
        print("\n".join(lines))
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as out:
            out.write(f"findings={len(failing)}\n")


if __name__ == "__main__":
    main()
