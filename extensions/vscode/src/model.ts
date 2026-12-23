// The internal model shared by the GitStrip scanner path and the built-in basic check.
// Nothing here imports `vscode`, so it can be tested with plain Node.

import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';

export type Risk = 'info' | 'caution' | 'high' | 'critical';
export type Action = 'remove' | 'warn';

export const RISKS: readonly Risk[] = ['critical', 'high', 'caution', 'info'];

export interface Indicator {
    rule: string;
    title: string;
    risk: Risk;
    lines: number[];
}

/** Same shape as a finding in `gitstrip-scan --json` (see JSONReport.swift). */
export interface Finding {
    rule: string;
    title: string;
    kind: string;
    risk: Risk;
    action: Action;
    /** Relative to the scanned folder (possibly prefixed by the folder's own name). */
    path: string;
    /** Non-empty when the finding is inside an archive in the folder. */
    container: string;
    name: string;
    trigger: string;
    summary: string;
    indicators: Indicator[];
    excerpt?: string;
}

export interface ScanResult {
    /** "gitstrip" for the full scanner, "basic" for the built-in check. */
    source: 'gitstrip' | 'basic';
    toolVersion: string;
    target: string;
    scannedFiles: number;
    findings: Finding[];
    /** Why the basic check was used, if it was. */
    note?: string;
}

const MAX_FINDINGS = 5000;
const MAX_TEXT = 2000;
const MAX_EXCERPT = 4000;

function str(value: unknown, max = MAX_TEXT): string {
    if (typeof value !== 'string') {
        return '';
    }
    return value.length > max ? value.slice(0, max) + '…' : value;
}

export function toRisk(value: unknown): Risk {
    const v = typeof value === 'string' ? value.toLowerCase() : '';
    return (RISKS as readonly string[]).includes(v) ? (v as Risk) : 'caution';
}

export function riskRank(risk: Risk): number {
    return { info: 0, caution: 1, high: 2, critical: 3 }[risk];
}

function toFinding(raw: unknown): Finding | undefined {
    if (typeof raw !== 'object' || raw === null) {
        return undefined;
    }
    const r = raw as Record<string, unknown>;
    const indicators: Indicator[] = Array.isArray(r.indicators)
        ? r.indicators.slice(0, 50).flatMap((i): Indicator[] => {
            if (typeof i !== 'object' || i === null) {
                return [];
            }
            const ii = i as Record<string, unknown>;
            const lines = Array.isArray(ii.lines)
                ? ii.lines.filter((n): n is number => typeof n === 'number' && Number.isInteger(n) && n > 0).slice(0, 50)
                : [];
            return [{ rule: str(ii.rule, 200), title: str(ii.title, 500), risk: toRisk(ii.risk), lines }];
        })
        : [];
    const excerpt = typeof r.excerpt === 'string' ? str(r.excerpt, MAX_EXCERPT) : undefined;
    return {
        rule: str(r.rule, 200),
        title: str(r.title, 500),
        kind: str(r.kind, 100),
        risk: toRisk(r.risk),
        action: r.action === 'remove' ? 'remove' : 'warn',
        path: str(r.path, 4096),
        container: str(r.container, 4096),
        name: str(r.name, 1000),
        trigger: str(r.trigger),
        summary: str(r.summary),
        indicators,
        excerpt,
    };
}

/** Parses `gitstrip-scan --json` output. Throws if it is not a report. */
export function parseReport(json: string): ScanResult {
    const data: unknown = JSON.parse(json);
    if (typeof data !== 'object' || data === null || !Array.isArray((data as Record<string, unknown>).findings)) {
        throw new Error('gitstrip-scan did not return a report');
    }
    const d = data as Record<string, unknown>;
    const findings = (d.findings as unknown[]).slice(0, MAX_FINDINGS).flatMap((f) => {
        const finding = toFinding(f);
        return finding ? [finding] : [];
    });
    return {
        source: 'gitstrip',
        toolVersion: str(d.version, 100),
        target: str(d.target, 4096),
        scannedFiles: typeof d.scannedFiles === 'number' ? d.scannedFiles : 0,
        findings,
    };
}

/**
 * Whether a finding should interrupt with a modal warning: it is on disk (not inside an archive),
 * not git history, and either GitStrip would remove it or it is rated high or critical.
 */
/**
 * Rules for things that cannot run just because the folder was opened: they need a further step
 * from the person. Listed, but never a modal warning. The value says what would make them run.
 */
export const NEEDS_A_STEP: Readonly<Record<string, string>> = {
    'node-modules': 'These packages run only when you run the project, its scripts or tests (node, npm, yarn or pnpm), or when a tool loads them.',
    devcontainer: 'A dev container runs its commands only if you choose “Reopen in Container” (or rebuild it).',
};

export function isUrgent(f: Finding): boolean {
    if (f.container !== '' || f.kind === 'gitHistory' || f.rule in NEEDS_A_STEP) {
        return false;
    }
    return f.action === 'remove' || f.risk === 'high' || f.risk === 'critical';
}

export type Decision = 'clean' | 'modal' | 'notify';

export function decide(findings: Finding[]): Decision {
    if (findings.length === 0) {
        return 'clean';
    }
    return findings.some(isUrgent) ? 'modal' : 'notify';
}

/** sha256 of the sorted, de-duplicated `rule|path|risk` lines of the findings. */
export function fingerprint(findings: Finding[]): string {
    const lines = Array.from(new Set(findings.map((f) => `${f.rule}|${f.container ? f.container + '!' : ''}${f.path}|${f.risk}`))).sort();
    return createHash('sha256').update(lines.join('\n'), 'utf8').digest('hex');
}

export function sortFindings(findings: Finding[]): Finding[] {
    return [...findings].sort((a, b) => {
        const u = Number(isUrgent(b)) - Number(isUrgent(a));
        if (u !== 0) {
            return u;
        }
        const r = riskRank(b.risk) - riskRank(a.risk);
        return r !== 0 ? r : a.path.localeCompare(b.path);
    });
}

/** One line in plain words for a finding, used in the modal and notifications. */
export function plainLine(f: Finding): string {
    const where = f.container ? `${f.path} (inside ${f.container})` : f.path;
    const what = f.title || f.name || f.rule;
    const when = f.trigger ? ` — runs on ${f.trigger}` : '';
    return `${what}: ${where}${when}`;
}

/** Text of the modal warning: count and the top three items. */
export function modalSummary(result: ScanResult, folderName: string): string {
    const sorted = sortFindings(result.findings);
    const urgent = sorted.filter(isUrgent);
    const top = urgent.slice(0, 3).map((f) => `• ${plainLine(f)}`);
    const more = urgent.length > 3 ? `\n…and ${urgent.length - 3} more.` : '';
    const basic = result.source === 'basic'
        ? '\n\nThis was a basic check. GitStrip for macOS does the full one.'
        : '';
    return `“${folderName}” contains ${urgent.length} thing${urgent.length === 1 ? '' : 's'} that can run code on your computer by themselves:\n\n`
        + top.join('\n') + more
        + '\n\nDo not trust this folder: keep Restricted Mode, and do not run git, npm or tasks in it until you have read what was found. Fake job interview tasks use exactly this to steal passwords, keys and crypto wallets.'
        + basic;
}

/**
 * The real file a finding points at, if there is one inside the folder. Scanner paths may start
 * with the folder's own name. Never returns a path outside `folder`.
 */
export function resolveFindingFile(folder: string, f: Finding): string | undefined {
    if (f.container !== '' || f.path === '') {
        return undefined;
    }
    const root = path.resolve(folder);
    const parts = f.path.split('/').filter((p) => p !== '' && p !== '.');
    if (parts.some((p) => p === '..')) {
        return undefined;
    }
    const candidates = [parts];
    if (parts.length > 1 && parts[0] === path.basename(root)) {
        candidates.push(parts.slice(1));
    }
    for (const c of candidates) {
        const full = path.join(root, ...c);
        if (!full.startsWith(root + path.sep)) {
            continue;
        }
        try {
            const st = fs.lstatSync(full);
            if (st.isFile()) {
                return full;
            }
            // A folder finding (".vscode"): point at its most telling file if one exists.
            if (st.isDirectory()) {
                for (const name of ['tasks.json', 'settings.json', 'mcp.json', 'devcontainer.json', 'settings.local.json', 'workspace.xml']) {
                    const inner = path.join(full, name);
                    try {
                        if (fs.lstatSync(inner).isFile()) {
                            return inner;
                        }
                    } catch {
                        // not there
                    }
                }
            }
        } catch {
            // not there
        }
    }
    return undefined;
}
