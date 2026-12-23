#!/usr/bin/env python3
"""Turns gitstrip-scan's JSON result into a job summary, file annotations and step outputs.

    report.py <report.json> <fail-on> <scanned path>

Every string in the report comes from the repository being scanned, so it is untrusted: it is
escaped for workflow commands (so a crafted file name cannot inject one) and for Markdown/HTML.
"""
import html
import json
import os
import sys

RISKS = ["info", "caution", "high", "critical"]
LABELS = {"critical": "Critical", "high": "High risk", "caution": "Caution", "info": "Info"}


def command_data(text: str) -> str:
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def command_property(text: str) -> str:
    return command_data(text).replace(":", "%3A").replace(",", "%2C")


def cell(text: str) -> str:
    """Safe inside a Markdown table cell: HTML-escaped, no pipes or line breaks, no stray backticks."""
    text = html.escape(" ".join(text.split()), quote=True)
    return text.replace("|", "&#124;").replace("`", "&#96;").replace("[", "&#91;").replace("]", "&#93;")


def main() -> None:
    report_path, fail_on, scanned = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(report_path, encoding="utf-8") as f:
        report = json.load(f)
    threshold = RISKS.index(fail_on)
    findings = report.get("findings", [])
    failing = [f for f in findings if RISKS.index(f.get("risk", "info")) >= threshold]
    workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd())
    base = scanned if os.path.isdir(scanned) else None

    for f in failing[:50]:
        title = f"{f.get('title', f.get('rule', 'finding'))} ({LABELS.get(f.get('risk'), f.get('risk'))})"
        message = f"{f.get('summary', '')} Runs when: {f.get('trigger', '')}"
        props = [f"title={command_property(title)}"]
        if base and not f.get("container"):
            candidate = os.path.normpath(os.path.join(base, f.get("path", "")))
            if os.path.isfile(candidate):
                rel = os.path.relpath(os.path.realpath(candidate), os.path.realpath(workspace))
                if not rel.startswith(".."):
                    props.insert(0, f"file={command_property(rel)}")
                    lines = sorted({n for i in f.get("indicators", []) for n in i.get("lines", [])})
                    if lines:
                        props.insert(1, f"line={lines[0]}")
        level = "error" if f.get("action") == "remove" or f.get("risk") == "critical" else "warning"
        print(f"::{level} {','.join(props)}::{command_data(message)}")

    lines = ["## GitStrip", ""]
    counts = report.get("counts", {})
    if not findings:
        lines.append(f"No hooks, auto-run settings or hidden code found in {report.get('scannedFiles', 0)} files.")
    else:
        lines.append(f"{len(failing)} finding(s) at **{LABELS[fail_on]}** or above "
                     f"(critical {counts.get('critical', 0)}, high {counts.get('high', 0)}, caution {counts.get('caution', 0)}), "
                     f"in {report.get('scannedFiles', 0)} files.")
        lines += ["", "| Risk | What | Where | Runs when |", "| --- | --- | --- | --- |"]
        ordered = sorted(findings, key=lambda f: -RISKS.index(f.get("risk", "info")))
        for f in ordered[:100]:
            where = f.get("path", "")
            if f.get("container"):
                where = f"{f['container']} ▸ {where}"
            lines.append(f"| {LABELS.get(f.get('risk'), '')} | {cell(f.get('title', ''))} | {cell(where)} | {cell(f.get('trigger', ''))} |")
        if len(findings) > 100:
            lines.append(f"| | …and {len(findings) - 100} more | | |")
        lines += ["", "GitStrip only reads files; nothing was run. Details of each rule: "
                  "https://github.com/GitStrip/gitstrip/blob/main/docs/rules.md"]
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
