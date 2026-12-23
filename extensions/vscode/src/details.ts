// HTML for the read-only details view. Every string from a finding came from the untrusted
// project, so all of it is escaped, and the page allows no scripts at all.

import { Finding, isUrgent, NEEDS_A_STEP, Risk, RISKS, ScanResult, sortFindings } from './model';

export function escapeHtml(s: string): string {
    return s.replace(/[&<>"'`]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;', '`': '&#96;' }[c] as string));
}

/** Makes invisible and direction-changing characters visible, as GitStrip does: ⟦U+202E⟧. */
export function showInvisible(s: string): string {
    return s.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\u00AD\u061C\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]/g,
        (c) => `⟦U+${c.codePointAt(0)!.toString(16).toUpperCase().padStart(4, '0')}⟧`);
}

const RISK_LABEL: Record<Risk, string> = { critical: 'Critical', high: 'High', caution: 'Caution', info: 'Information' };

function text(s: string): string {
    return escapeHtml(showInvisible(s));
}

function findingHtml(f: Finding): string {
    const where = f.container ? `${f.path} (inside the archive ${f.container})` : f.path;
    const notes: string[] = [];
    if (f.container) {
        notes.push('This is inside an archive in the folder. It cannot run just because you opened the folder, but do not extract the archive here.');
    }
    if (f.rule in NEEDS_A_STEP) {
        notes.push(`This cannot run just because you opened the folder. ${NEEDS_A_STEP[f.rule]}`);
    }
    if (f.kind === 'gitHistory') {
        notes.push('This is on another branch, tag or stash. It is not on disk now, but it would be if you switched branch (for example “git checkout docs”).');
    }
    const indicators = f.indicators.length === 0 ? '' : '<ul class="ind">' + f.indicators.map((i) =>
        `<li><span class="pill ${i.risk}">${RISK_LABEL[i.risk]}</span> ${text(i.title)}${i.lines.length ? ` <span class="muted">(line${i.lines.length > 1 ? 's' : ''} ${i.lines.join(', ')})</span>` : ''}</li>`).join('') + '</ul>';
    const excerpt = f.excerpt ? `<details><summary>Show the start of the file (as text, never run)</summary><pre>${text(f.excerpt)}</pre></details>` : '';
    return `<section class="finding ${f.risk}">
<h3><span class="pill ${f.risk}">${RISK_LABEL[f.risk]}</span> ${text(f.title || f.rule)}${isUrgent(f) ? ' <span class="pill urgent">Can run by itself</span>' : ''}</h3>
<p class="path"><code>${text(where)}</code>${f.name && f.name !== f.path ? ` — ${text(f.name)}` : ''}</p>
${f.trigger ? `<p><strong>Runs on:</strong> ${text(f.trigger)}</p>` : ''}
${f.summary ? `<p>${text(f.summary)}</p>` : ''}
${notes.map((n) => `<p class="note">${escapeHtml(n)}</p>`).join('')}
${indicators}
${excerpt}
<p class="muted">Rule: ${text(f.rule)} · ${f.action === 'remove' ? 'GitStrip removes this from a cleaned copy' : 'GitStrip cannot clean this: read it'}</p>
</section>`;
}

export function detailsHtml(result: ScanResult, folder: string, cspSource: string): string {
    const sorted = sortFindings(result.findings);
    const groups = RISKS.map((risk) => ({ risk, items: sorted.filter((f) => f.risk === risk) })).filter((g) => g.items.length > 0);
    const urgent = sorted.filter(isUrgent).length;
    const source = result.source === 'gitstrip'
        ? `Checked by gitstrip-scan ${text(result.toolVersion)}.`
        : `This was a basic check built into the extension${result.note ? ` (${escapeHtml(result.note)})` : ''}. GitStrip for macOS does the full one: archives, other branches, files hiding code and more.`;
    const headline = result.findings.length === 0
        ? '<p class="ok">Nothing was found that would run by itself.</p>'
        : urgent > 0
            ? `<p class="warn"><strong>${urgent} item${urgent === 1 ? '' : 's'} can run code on your computer by ${urgent === 1 ? 'itself' : 'themselves'}.</strong> Do not trust this folder: keep Restricted Mode, and do not run git, npm or tasks in it. Use GitStrip to make a cleaned copy, and run the project only in its sandbox.</p>`
            : '<p>Nothing on disk would run by itself, but read the items below. Items in archives or on other branches matter if you extract the archive or switch branch.</p>';
    return `<!DOCTYPE html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline' ${escapeHtml(cspSource)}; img-src 'none'; script-src 'none'; font-src 'none'; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none';">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>GitStrip</title>
<style>
body { font-family: var(--vscode-font-family); font-size: var(--vscode-font-size); color: var(--vscode-foreground); padding: 0 1.5em 2em; line-height: 1.45; }
h1 { font-size: 1.4em; } h2 { font-size: 1.15em; margin-top: 1.6em; } h3 { font-size: 1em; margin: 0 0 .4em; }
code, pre { font-family: var(--vscode-editor-font-family); font-size: var(--vscode-editor-font-size); }
pre { white-space: pre-wrap; word-break: break-all; background: var(--vscode-textCodeBlock-background); padding: .8em; border-radius: 4px; max-height: 30em; overflow: auto; }
.finding { border-left: 4px solid var(--vscode-panel-border); padding: .6em 1em; margin: .8em 0; background: var(--vscode-editorWidget-background); }
.finding.critical { border-left-color: var(--vscode-errorForeground); } .finding.high { border-left-color: var(--vscode-editorWarning-foreground); }
.pill { display: inline-block; font-size: .8em; padding: 0 .5em; border-radius: 8px; border: 1px solid currentColor; }
.pill.critical, .pill.urgent { color: var(--vscode-errorForeground); } .pill.high { color: var(--vscode-editorWarning-foreground); }
.muted { opacity: .75; font-size: .9em; } .note { font-style: italic; }
.warn { border: 1px solid var(--vscode-inputValidation-errorBorder); background: var(--vscode-inputValidation-errorBackground); padding: .8em; }
.ok { border: 1px solid var(--vscode-panel-border); padding: .8em; }
ul.ind { padding-left: 1.2em; }
</style>
</head>
<body>
<h1>GitStrip: ${text(folder)}</h1>
${headline}
<p class="muted">${source} Everything below is shown as text and was never run.</p>
${groups.map((g) => `<h2>${RISK_LABEL[g.risk]} (${g.items.length})</h2>${g.items.map(findingHtml).join('\n')}`).join('\n')}
<h2>What to do</h2>
<ul>
<li>Keep this window in Restricted Mode. Do not choose “Trust”.</li>
<li>Do not run git, npm, yarn, pnpm or any task in this folder.</li>
<li>Open the original archive or folder in GitStrip (macOS) to remove these items and get a cleaned copy.</li>
<li>If you already ran something, use another device to change your passwords and move any crypto, and revoke SSH keys and access tokens.</li>
</ul>
</body>
</html>`;
}
