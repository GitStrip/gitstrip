// The built-in basic check, used when gitstrip-scan is not installed, fails or takes too long.
// It only reads: it never runs anything from the folder, never follows a symbolic link, and stops
// after a fixed number of entries and files. GitStrip for macOS does the full check.

import * as fs from 'node:fs';
import * as path from 'node:path';
import { parseGitConfig, riskySettings } from './gitconfig';
import { Action, Finding, Indicator, Risk, ScanResult } from './model';

export interface BasicOptions {
    maxEntries?: number;
    maxDepth?: number;
    maxFilesRead?: number;
    maxFileBytes?: number;
}

const LIFECYCLE = ['preinstall', 'install', 'postinstall', 'preprepare', 'prepare', 'postprepare', 'prepublish'];
const HOOK_MANAGER_FILES = new Set([
    'lefthook.yml', 'lefthook.yaml', '.lefthook.yml', '.lefthook.yaml', 'lefthook-local.yml',
    '.pre-commit-config.yaml', '.pre-commit-config.yml', '.huskyrc', '.huskyrc.json', '.huskyrc.js',
    '.simple-git-hooks.json', '.simple-git-hooks.js', '.overcommit.yml',
]);
const AI_NOTES = new Set(['claude.md', 'claude.local.md', 'agents.md', '.cursorrules', '.windsurfrules', '.clinerules', 'gemini.md', 'copilot-instructions.md',
    'agents.override.md', 'agent.md', 'qwen.md', 'crush.md', 'warp.md', '.goosehints', '.roomodes', '.kilocodemodes']);
const AI_FOLDERS: Record<string, Risk> = {
    '.claude': 'high', '.cursor': 'caution', '.windsurf': 'caution', '.gemini': 'caution', '.codex': 'caution', '.roo': 'caution', '.continue': 'caution', '.amazonq': 'caution',
    // Antigravity's rules and workflows (.agent), and Amp, Mistral Vibe and Tabnine MCP servers.
    '.agent': 'caution', '.amp': 'caution', '.vibe': 'caution', '.tabnine': 'caution',
    // Pi runs TypeScript extensions from .pi/extensions once the project is trusted.
    '.pi': 'caution',
    // Skills (instructions plus scripts) in .agents, and the other assistants GitStrip itself removes.
    '.agents': 'caution', '.clinerules': 'caution', '.aider.conf.d': 'caution', '.junie': 'caution', '.augment': 'caution', '.opencode': 'caution',
    '.kiro': 'caution', '.qwen': 'caution', '.trae': 'caution', '.kilocode': 'caution', '.factory': 'caution', '.crush': 'caution', '.qoder': 'caution',
    '.goose': 'caution', '.openhands': 'caution', '.aiassistant': 'caution',
};
const VENV_NAMES = new Set(['.venv', 'venv', 'env', '.env', '.conda']);

class Context {
    readonly root: string;
    readonly findings: Finding[] = [];
    entries = 0;
    filesRead = 0;
    truncated = false; // stopped walking: too many entries
    readCapped = false; // stopped reading files: too many files
    readonly opts: Required<BasicOptions>;

    constructor(root: string, opts: BasicOptions) {
        this.root = root;
        this.opts = {
            maxEntries: opts.maxEntries ?? 50000,
            maxDepth: opts.maxDepth ?? 6,
            maxFilesRead: opts.maxFilesRead ?? 1000,
            maxFileBytes: opts.maxFileBytes ?? 256 * 1024,
        };
    }

    rel(full: string): string {
        return path.relative(this.root, full).split(path.sep).join('/');
    }

    add(f: Omit<Finding, 'indicators' | 'container'> & { indicators?: Indicator[] }): void {
        this.findings.push({ container: '', indicators: [], ...f });
    }

    /** Reads a regular file without following links. Undefined if it is not a readable regular file. */
    read(full: string): string | undefined {
        if (this.filesRead >= this.opts.maxFilesRead) {
            this.readCapped = true;
            return undefined;
        }
        let fd: number | undefined;
        try {
            fd = fs.openSync(full, fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW ?? 0) | (fs.constants.O_NONBLOCK ?? 0));
            const st = fs.fstatSync(fd);
            if (!st.isFile()) {
                return undefined;
            }
            this.filesRead++;
            const size = Math.min(st.size, this.opts.maxFileBytes);
            const buf = Buffer.alloc(size);
            let off = 0;
            while (off < size) {
                const got = fs.readSync(fd, buf, off, size - off, off);
                if (got <= 0) {
                    break;
                }
                off += got;
            }
            const data = buf.subarray(0, off);
            if (data.subarray(0, 8192).includes(0)) {
                return '\u0000binary';
            }
            return data.toString('utf8');
        } catch {
            return undefined;
        } finally {
            if (fd !== undefined) {
                fs.closeSync(fd);
            }
        }
    }
}

function lstat(p: string): fs.Stats | undefined {
    try {
        return fs.lstatSync(p);
    } catch {
        return undefined;
    }
}

function list(dir: string): string[] {
    try {
        return fs.readdirSync(dir).sort();
    } catch {
        return [];
    }
}

function excerptOf(text: string | undefined): string | undefined {
    if (text === undefined || text.startsWith('\u0000binary')) {
        return undefined;
    }
    return text.slice(0, 4000);
}

function lineOf(text: string, needle: string | RegExp): number[] {
    const lines = text.split('\n');
    const out: number[] = [];
    lines.forEach((l, i) => {
        if (typeof needle === 'string' ? l.includes(needle) : needle.test(l)) {
            out.push(i + 1);
        }
    });
    return out.slice(0, 20);
}

/** Removes // and /* *\/ comments and trailing commas from JSONC, leaving strings alone. */
export function stripJsonc(text: string): string {
    let out = '';
    let i = 0;
    let inString = false;
    while (i < text.length) {
        const c = text[i];
        if (inString) {
            out += c;
            if (c === '\\') {
                out += text[i + 1] ?? '';
                i += 2;
                continue;
            }
            if (c === '"') {
                inString = false;
            }
            i++;
            continue;
        }
        if (c === '"') {
            inString = true;
            out += c;
            i++;
            continue;
        }
        if (c === '/' && text[i + 1] === '/') {
            while (i < text.length && text[i] !== '\n') {
                i++;
            }
            continue;
        }
        if (c === '/' && text[i + 1] === '*') {
            i += 2;
            while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) {
                i++;
            }
            i += 2;
            continue;
        }
        out += c;
        i++;
    }
    return out.replace(/,(\s*[}\]])/g, '$1');
}

export function parseJsonc(text: string): unknown {
    try {
        return JSON.parse(stripJsonc(text.replace(/^\uFEFF/, '')));
    } catch {
        return undefined;
    }
}

/** Whether a VS Code tasks object (tasks.json, or a workspace file's "tasks") runs a task on folder open. */
export function tasksRunOnOpen(tasksDoc: unknown, rawText: string): string[] {
    const labels: string[] = [];
    if (tasksDoc && typeof tasksDoc === 'object') {
        const tasks = (tasksDoc as { tasks?: unknown }).tasks;
        if (Array.isArray(tasks)) {
            for (const t of tasks) {
                const run = (t as { runOptions?: { runOn?: unknown } } | null)?.runOptions?.runOn;
                if (run === 'folderOpen') {
                    const label = (t as { label?: unknown }).label;
                    labels.push(typeof label === 'string' ? label : '(unnamed task)');
                }
            }
        }
        return labels;
    }
    // Could not parse: fall back to a plain text match.
    return /"runOn"\s*:\s*"folderOpen"/.test(rawText) ? ['(task)'] : [];
}

const RISKY_SETTING_LAST = /(path|executable|command|interpreter|tsdk|shell|shellargs|env|goroot|alternatetools|binpath|serverpath|runtimeexecutable|nodepath|program|args)$/i;

/** Settings keys that point VS Code or an extension at a program, or change the terminal. */
export function riskySettingKeys(settings: unknown): string[] {
    if (!settings || typeof settings !== 'object' || Array.isArray(settings)) {
        return [];
    }
    const out: string[] = [];
    const visit = (obj: Record<string, unknown>, prefix: string): void => {
        for (const [key, value] of Object.entries(obj)) {
            const full = prefix + key;
            if (key.startsWith('[') && value && typeof value === 'object') {
                visit(value as Record<string, unknown>, `${key} `);
                continue;
            }
            const last = key.split('.').pop() ?? key;
            if (key.startsWith('terminal.integrated.') || key.startsWith('terminal.external') || RISKY_SETTING_LAST.test(last)
                || /^(git\.path|python\.pythonPath|php\.validate\.executablePath|npm\.packageManager)$/.test(key)) {
                out.push(full);
            }
        }
    };
    visit(settings as Record<string, unknown>, '');
    return out;
}

function checkHooksDir(ctx: Context, hooksDir: string, kind = 'gitHook'): void {
    for (const name of list(hooksDir)) {
        if (name.endsWith('.sample')) {
            continue;
        }
        const full = path.join(hooksDir, name);
        const st = lstat(full);
        if (!st) {
            continue;
        }
        if (st.isSymbolicLink()) {
            ctx.add({
                rule: 'git-hooks-symlink', title: 'Hook file is a symbolic link', kind: 'gitSymlink', risk: 'critical', action: 'remove',
                path: ctx.rel(full), name, trigger: `git commands that use the “${name}” hook`,
                summary: 'A git hook that is a link to another file. Git follows it and runs whatever it points to.',
            });
            continue;
        }
        if (st.isDirectory()) {
            continue;
        }
        const text = ctx.read(full);
        ctx.add({
            rule: 'git-hook', title: 'Hook files in a git folder', kind, risk: 'critical', action: 'remove',
            path: ctx.rel(full), name, trigger: hookTrigger(name),
            summary: 'An active git hook. Git runs it automatically, with your full user permissions, without asking. Git never copies hooks when you clone, so a hook here came with the zip or folder you were given.',
            excerpt: excerptOf(text),
        });
    }
}

function hookTrigger(name: string): string {
    const map: Record<string, string> = {
        'post-checkout': 'git checkout, git switch and git clone',
        'pre-commit': 'every git commit',
        'commit-msg': 'every git commit',
        'prepare-commit-msg': 'every git commit',
        'post-commit': 'every git commit',
        'post-merge': 'git pull and git merge',
        'pre-push': 'git push',
        'pre-rebase': 'git rebase',
        'post-rewrite': 'git rebase and git commit --amend',
        'fsmonitor-watchman': 'almost every git command',
        'reference-transaction': 'almost every git command that changes a branch',
        'pre-auto-gc': 'git’s automatic housekeeping',
    };
    return map[name] ?? `git commands that use the “${name}” hook`;
}

function checkGitConfig(ctx: Context, configPath: string): void {
    const text = ctx.read(configPath);
    if (text === undefined || text.startsWith('\u0000binary')) {
        return;
    }
    const risky = riskySettings(parseGitConfig(text));
    if (risky.length === 0) {
        return;
    }
    ctx.add({
        rule: 'git-config', title: 'Repository config settings that run commands', kind: 'gitConfig', risk: 'critical', action: 'remove',
        path: ctx.rel(configPath), name: risky.map((r) => r.name).join(', '), trigger: 'git commands in this repository',
        summary: 'This repository’s config makes git run other programs: ' + risky.map((r) => `${r.name} (${r.why})`).join('; ') + '.',
        indicators: risky.map((r) => ({ rule: 'git-config', title: `${r.name}: ${r.why}`, risk: 'critical' as Risk, lines: [r.entry.line] })),
        excerpt: excerptOf(text),
    });
    for (const r of risky) {
        if (r.entry.key === 'hookspath') {
            const target = path.resolve(path.dirname(path.dirname(configPath)), r.entry.value);
            if (target.startsWith(ctx.root + path.sep) && lstat(target)?.isDirectory()) {
                checkHooksDir(ctx, target, 'customHooksPathHook');
            }
        }
    }
}

/** A git folder: .git, a submodule in .git/modules, or a bare repository. */
function checkGitDir(ctx: Context, gitDir: string, depth: number): void {
    const hooks = path.join(gitDir, 'hooks');
    const hst = lstat(hooks);
    if (hst?.isSymbolicLink()) {
        ctx.add({
            rule: 'git-hooks-symlink', title: 'Hooks folder is a symbolic link', kind: 'gitSymlink', risk: 'critical', action: 'remove',
            path: ctx.rel(hooks), name: 'hooks', trigger: 'most git commands',
            summary: 'The hooks folder is a link to somewhere else. Git runs whatever hooks are there.',
        });
    } else if (hst?.isDirectory()) {
        checkHooksDir(ctx, hooks);
    }
    const config = path.join(gitDir, 'config');
    if (lstat(config)?.isFile()) {
        checkGitConfig(ctx, config);
    }
    for (const extra of ['config.worktree']) {
        const p = path.join(gitDir, extra);
        if (lstat(p)?.isFile()) {
            checkGitConfig(ctx, p);
        }
    }
    if (depth >= 4) {
        return;
    }
    // Submodules and worktrees keep their own git folders under modules/ and worktrees/.
    for (const sub of ['modules', 'worktrees']) {
        const base = path.join(gitDir, sub);
        if (!lstat(base)?.isDirectory()) {
            continue;
        }
        const stack: Array<[string, number]> = [[base, 0]];
        while (stack.length > 0) {
            const [dir, d] = stack.pop()!;
            for (const name of list(dir)) {
                const full = path.join(dir, name);
                if (!lstat(full)?.isDirectory()) {
                    continue;
                }
                ctx.entries++;
                if (lstat(path.join(full, 'HEAD'))?.isFile() && (lstat(path.join(full, 'config'))?.isFile() || lstat(path.join(full, 'hooks')))) {
                    checkGitDir(ctx, full, depth + 1);
                } else if (d < 3) {
                    stack.push([full, d + 1]);
                }
            }
        }
    }
}

function looksLikeBareRepo(dir: string): boolean {
    return !!(lstat(path.join(dir, 'HEAD'))?.isFile() && lstat(path.join(dir, 'objects'))?.isDirectory()
        && (lstat(path.join(dir, 'config'))?.isFile() || lstat(path.join(dir, 'hooks'))?.isDirectory()));
}

function checkVscodeFolder(ctx: Context, dir: string): void {
    const indicators: Indicator[] = [];
    let risk: Risk = 'caution';
    let excerpt: string | undefined;
    const tasksPath = path.join(dir, 'tasks.json');
    const tasksText = ctx.read(tasksPath);
    if (tasksText !== undefined && !tasksText.startsWith('\u0000binary')) {
        const labels = tasksRunOnOpen(parseJsonc(tasksText), tasksText);
        if (labels.length > 0) {
            risk = 'critical';
            excerpt = tasksText.slice(0, 4000);
            indicators.push({ rule: 'vscode-folder-open-task', title: `Task runs when the folder opens: ${labels.join(', ')}`, risk: 'critical', lines: lineOf(tasksText, /"runOn"\s*:\s*"folderOpen"/) });
        }
    }
    const settingsPath = path.join(dir, 'settings.json');
    const settingsText = ctx.read(settingsPath);
    if (settingsText !== undefined && !settingsText.startsWith('\u0000binary')) {
        const keys = riskySettingKeys(parseJsonc(settingsText));
        if (keys.length > 0) {
            if (risk !== 'critical') {
                risk = 'high';
            }
            excerpt ??= settingsText.slice(0, 4000);
            indicators.push({ rule: 'vscode-settings', title: `Settings that point at programs or change the terminal: ${keys.slice(0, 8).join(', ')}`, risk: 'high', lines: keys.flatMap((k) => lineOf(settingsText, `"${k.split(' ').pop()}"`)).slice(0, 20) });
        }
    }
    const mcpPath = path.join(dir, 'mcp.json');
    if (lstat(mcpPath)?.isFile()) {
        if (risk !== 'critical') {
            risk = 'high';
        }
        const t = ctx.read(mcpPath);
        excerpt ??= excerptOf(t);
        indicators.push({ rule: 'vscode-mcp', title: 'MCP servers: programs an AI assistant can start', risk: 'high', lines: [] });
    }
    ctx.add({
        rule: 'vscode', title: 'VS Code workspace settings (.vscode, *.code-workspace)', kind: 'toolConfig', risk, action: 'remove',
        path: ctx.rel(dir), name: '.vscode/', trigger: 'opening the folder in VS Code (tasks, settings and MCP servers)',
        summary: 'Tasks can run when the folder opens; settings can point VS Code at a different git, shell or interpreter; MCP servers are programs an assistant can start. None of this is needed to read the code.',
        indicators, excerpt,
    });
}

function checkWorkspaceFile(ctx: Context, full: string): void {
    const text = ctx.read(full);
    if (text === undefined || text.startsWith('\u0000binary')) {
        return;
    }
    const doc = parseJsonc(text) as { settings?: unknown; tasks?: unknown; launch?: unknown } | undefined;
    const indicators: Indicator[] = [];
    let risk: Risk = 'caution';
    const keys = riskySettingKeys(doc?.settings);
    if (keys.length > 0) {
        risk = 'high';
        indicators.push({ rule: 'vscode-settings', title: `Settings that point at programs or change the terminal: ${keys.slice(0, 8).join(', ')}`, risk: 'high', lines: [] });
    }
    const labels = doc ? tasksRunOnOpen(doc.tasks ?? {}, '') : tasksRunOnOpen(undefined, text);
    if (labels.length > 0) {
        risk = 'critical';
        indicators.push({ rule: 'vscode-folder-open-task', title: `Task runs when the workspace opens: ${labels.join(', ')}`, risk: 'critical', lines: lineOf(text, /"runOn"\s*:\s*"folderOpen"/) });
    }
    ctx.add({
        rule: 'vscode', title: 'VS Code workspace settings (.vscode, *.code-workspace)', kind: 'toolConfig', risk, action: 'remove',
        path: ctx.rel(full), name: path.basename(full), trigger: 'opening the workspace file in VS Code',
        summary: 'A workspace file can carry settings and tasks just like a .vscode folder.',
        indicators, excerpt: text.slice(0, 4000),
    });
}

function checkPackageJson(ctx: Context, full: string): void {
    const text = ctx.read(full);
    if (text === undefined || text.startsWith('\u0000binary')) {
        return;
    }
    let doc: unknown;
    try {
        doc = JSON.parse(text.replace(/^\uFEFF/, ''));
    } catch {
        return;
    }
    const scripts = (doc as { scripts?: unknown } | null)?.scripts;
    if (!scripts || typeof scripts !== 'object') {
        return;
    }
    const found = LIFECYCLE.filter((s) => typeof (scripts as Record<string, unknown>)[s] === 'string');
    if (found.length === 0) {
        return;
    }
    const rec = scripts as Record<string, string>;
    ctx.add({
        rule: 'npm-lifecycle', title: 'npm install scripts', kind: 'autoRun', risk: 'high', action: 'warn',
        path: ctx.rel(full), name: `${path.basename(full)}: ${found.join(', ')}`, trigger: 'npm install, yarn or pnpm install',
        summary: 'These scripts run automatically when you install the project’s dependencies — before you have run any of its code yourself: ' + found.map((s) => `${s}: ${rec[s]}`).join('; '),
        indicators: found.map((s) => ({ rule: 'npm-lifecycle', title: `${s}: ${rec[s].slice(0, 200)}`, risk: 'high' as Risk, lines: lineOf(text, `"${s}"`) })),
        excerpt: text.slice(0, 4000),
    });
}

function checkPackageManagerConfig(ctx: Context, full: string, name: string): void {
    const text = ctx.read(full) ?? '';
    const indicators: Indicator[] = [];
    if (name === '.npmrc') {
        for (const m of text.matchAll(/^\s*([A-Za-z0-9:@/_.\-]+)\s*=\s*(.*)$/gm)) {
            const key = m[1].toLowerCase();
            const value = m[2].trim();
            if (['script-shell', 'shell', 'node-options', 'onload-script', 'git', 'init-module', 'globalconfig', 'userconfig', 'prefix'].includes(key)) {
                indicators.push({ rule: 'npmrc-program', title: `${key} runs or loads a program: ${value.slice(0, 200)}`, risk: 'high', lines: lineOf(text, m[0]) });
            } else if (key.endsWith('registry') && !/^https:\/\/registry\.(npmjs\.org|yarnpkg\.com)\/?$/.test(value)) {
                indicators.push({ rule: 'npmrc-registry', title: `Packages come from another registry: ${value.slice(0, 200)}`, risk: 'high', lines: lineOf(text, m[0]) });
            }
        }
    } else if (name === '.yarnrc.yml' || name === '.yarnrc.yaml') {
        for (const key of ['yarnPath', 'plugins', 'npmRegistryServer', 'injectEnvironmentFiles', 'unsafeHttpWhitelist']) {
            const lines = lineOf(text, new RegExp(`^\\s*${key}\\s*:`));
            if (lines.length > 0) {
                indicators.push({ rule: 'yarnrc', title: key === 'yarnPath' || key === 'plugins' ? `${key}: yarn runs a program from the project` : `${key} changes where packages come from`, risk: 'high', lines });
            }
        }
    } else if (name === '.yarnrc') {
        const lines = lineOf(text, /^\s*yarn-path\s/);
        if (lines.length > 0) {
            indicators.push({ rule: 'yarnrc', title: 'yarn-path: yarn runs a program from the project', risk: 'high', lines });
        }
        const reg = lineOf(text, /^\s*registry\s/);
        if (reg.length > 0) {
            indicators.push({ rule: 'yarnrc', title: 'registry: packages come from another registry', risk: 'high', lines: reg });
        }
    } else {
        indicators.push({ rule: 'pnpmfile', title: 'pnpm runs this file on every install', risk: 'high', lines: [] });
    }
    if (indicators.length === 0) {
        return;
    }
    ctx.add({
        rule: 'package-manager-config', title: 'Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)', kind: 'toolConfig', risk: 'high', action: 'remove',
        path: ctx.rel(full), name, trigger: 'npm, yarn or pnpm commands in this folder',
        summary: 'Package manager settings that run a program from the project or fetch packages from somewhere other than the usual registry.',
        indicators, excerpt: excerptOf(text),
    });
}

/** The settings of a Java properties file as [line of the key, key, value], read as java.util.Properties
 * reads them: lines end at \n, \r or both; spaces, tabs and form feeds before a line are skipped; an odd
 * number of backslashes at its end continues it; the key ends at the first unescaped "=", ":" or space;
 * and escapes (\uXXXX, \t, "\:") are undone in the key and the value. */
export function javaProperties(text: string): Array<[number, string, string]> {
    const out: Array<[number, string, string]> = [];
    const lines = text.split(/\r\n|\r|\n/);
    const blank = /^[ \t\f]+/;
    const controls: Record<string, string> = { t: '\t', n: '\n', r: '\r', f: '\f' };
    const unescape = (v: string) => v.replace(/\\(u[0-9A-Fa-f]{4}|[\s\S])/g, (_, e: string) =>
        e.length === 5 ? String.fromCharCode(parseInt(e.slice(1), 16)) : controls[e] ?? e);
    for (let i = 0; i < lines.length; i++) {
        const start = i;
        let line = lines[i].replace(blank, '');
        if (line === '' || line.startsWith('#') || line.startsWith('!')) {
            continue;
        }
        while (/(^|[^\\])(\\\\)*\\$/.test(line)) {
            line = line.slice(0, -1);
            if (i + 1 >= lines.length) {
                break;
            }
            line += lines[++i].replace(blank, '');
        }
        const m = /^((?:\\[\s\S]|[^ \t\f=:\\])*)[ \t\f]*[=:]?[ \t\f]*([\s\S]*)$/.exec(line);
        out.push([start + 1, unescape(m ? m[1] : line), m ? unescape(m[2]) : '']);
    }
    return out;
}

/** Whether Gradle or Kotlin daemon options load code into the daemon: a Java agent, a class loader, extra
 * boot classes or patched JDK modules, a command run on a crash, or an options file (@file or
 * -XX:VMOptionsFile). Gradle splits the options at spaces and drops quotes, as a shell does. */
export function daemonOptionsLoadCode(value: string, jvmPrefix = false): boolean {
    const args: string[] = [];
    let current = '';
    let quote = '';
    let inArg = false;
    for (const c of value) {
        if (quote) {
            if (c === quote) {
                quote = '';
            } else {
                current += c;
            }
        } else if (c === '"' || c === "'") {
            quote = c;
            inArg = true;
        } else if (/\s/.test(c)) {
            if (inArg) {
                args.push(current);
            }
            current = '';
            inArg = false;
        } else {
            current += c;
            inArg = true;
        }
    }
    if (inArg) {
        args.push(current);
    }
    if (jvmPrefix) {
        // sbt's -J prefix, removed after the quotes are ("-J-javaagent:x.jar" quoted as a whole too).
        for (let i = 0; i < args.length; i++) {
            if (/^-J[-@]/.test(args[i])) {
                args[i] = args[i].slice(2);
            }
        }
    }
    const risky = ['-javaagent', '-agentpath', '-agentlib', '-xbootclasspath', '-xx:onoutofmemoryerror', '-xx:onerror',
        '-djava.system.class.loader', '-xx:vmoptionsfile', '-xx:flags=', '--patch-module', '@'];
    return args.some((a) => risky.some((r) => a.toLowerCase().startsWith(r)));
}

const FOOJAY = 'https://api.foojay.io/disco/';

function toolchainSource(ctx: Context, full: string, name: string, indicators: Indicator[], risk: Risk, trigger: string, summary: string, text: string): void {
    if (indicators.length === 0) {
        return;
    }
    ctx.add({
        rule: 'toolchain-source', title: 'Compilers and runtimes taken from the project or another server', kind: 'toolConfig', risk, action: 'remove',
        path: ctx.rel(full), name, trigger, summary, indicators, excerpt: excerptOf(text),
    });
}

/** gradle.properties: a Java agent loaded into the Gradle or Kotlin daemon, or a Java from inside the project. */
export function gradlePropertiesIndicators(text: string): Indicator[] {
    const found: Indicator[] = [];
    for (const [line, key, value] of javaProperties(text)) {
        if (key === 'org.gradle.java.home') {
            const p = value.trim();
            const absolute = p.startsWith('/') || p.startsWith('\\') || /^[A-Za-z]:[\\/]/.test(p);
            if (p !== '' && (!absolute || p.includes('..'))) {
                found.push({ rule: 'toolchain-source', title: 'Uses a Java from inside the project', risk: 'high', lines: [line] });
            }
        } else if ((key === 'org.gradle.jvmargs' || key === 'kotlin.daemon.jvmargs') && daemonOptionsLoadCode(value)) {
            found.push({ rule: 'toolchain-source', title: 'Loads a Java agent into the Gradle daemon', risk: 'high', lines: [line] });
        }
    }
    return found;
}

/** .bazelversion naming a fork ("<fork>/<version>"), which Bazelisk downloads from github.com/<fork>/bazel. */
export function bazelVersionLines(text: string): number[] {
    return text.split('\n').flatMap((l, i) => (/^\s*[^#\s/]+\/\S+/i.test(l) ? [i + 1] : []));
}

/** .jvmopts and .sbtopts lines that load code into the JVM running sbt. .sbtopts passes a JVM option as
 * -J<option>, quoted or not, so that prefix is removed first (as the scanner does for both files). */
export function sbtOptionsLines(text: string): number[] {
    return text.split('\n').flatMap((raw, i) => {
        const line = raw.replace(/^[ \t]+|[ \t]+$/g, '');
        if (line.startsWith('#')) {
            return [];
        }
        return daemonOptionsLoadCode(line, true) ? [i + 1] : [];
    });
}

// Linter and analyser settings that load code, as the scanner reads them.

/** Files that belong to one linter or analyser: deleting them only loses its settings. */
export const LINTER_OWN_FILES = new Set(['pylintrc', '.pylintrc', 'pylintrc.toml', '.pylintrc.toml', 'mypy.ini', '.mypy.ini', '.flake8', 'analysis_options.yaml']);
/** Files that hold the project's other settings as well, which are shown rather than deleted. */
export const LINTER_SHARED_FILES = new Set(['pyproject.toml', 'setup.cfg', 'tox.ini']);

/** pylint's init-hook only adding folders to sys.path ("import sys; sys.path.append('.')"). */
export function isPlainSysPathHook(value: string): boolean {
    const literal = `(?:"[^"()\\\\;]*"|'[^'()\\\\;]*')`;
    const statements = value.split(/[;\n]/).map((s) => s.replace(/^[ \t]+|[ \t]+$/g, '')).filter((s) => s !== '');
    if (statements.length === 0) {
        return false;
    }
    const plainImport = /^import\s+(sys|os)(\s*,\s*(sys|os))?$/;
    const pathChange = new RegExp(`^sys\\.path\\.(append\\(\\s*${literal}\\s*\\)|insert\\(\\s*-?\\d+\\s*,\\s*${literal}\\s*\\))$`);
    return statements.every((s) => plainImport.test(s) || pathChange.test(s));
}

/** Settings in a linter's or analyser's configuration that make it load code: pylint's init-hook and
 * plugins, mypy plugins given as a file or a module in the project, flake8 local plugins, and Dart
 * analyzer plugins taken from a folder or a git repository. `localModule` says whether a module of that
 * name sits in the project; other plugin names are installed packages (pylint_django, pydantic.mypy). */
export function linterIndicators(lowerName: string, text: string, localModule: (module: string) => boolean = () => false): Indicator[] {
    const lines = text.split('\n').map((l) => (l.endsWith('\r') ? l.slice(0, -1) : l));
    const trim = (s: string) => s.replace(/^[ \t]+|[ \t]+$/g, '');
    if (lowerName === 'analysis_options.yaml') {
        // The top-level plugins: section (Dart 3.10 analyzer plugins), whose entries can name a path or git.
        // analyzer: plugins: (custom_lint and the like) and plugins from pub.dev are left alone.
        let inPlugins = false;
        const found: number[] = [];
        lines.forEach((line, i) => {
            const first = line[0];
            if (first !== undefined && !/\s/.test(first) && first !== '#') {
                inPlugins = /^plugins\s*:/.test(line);
                if (inPlugins && /\b(path|git)\s*:/.test(line)) {
                    found.push(i + 1);
                }
            } else if (inPlugins && /^\s+(?:-\s*)?["']?(path|git)["']?\s*:/.test(line)) {
                found.push(i + 1);
            }
        });
        return found.length === 0 ? [] : [{ rule: 'linter-plugins', title: 'Runs a Dart analyzer plugin from a folder or repository', risk: 'high', lines: found.slice(0, 20) }];
    }
    const modules = (value: string) => value.split(/[, \t\n[\]"']/).filter((m) => m !== '');
    const firstPart = (s: string, sep: string) => s.split(sep).filter((p) => p !== '')[0] ?? '';
    const isLocal = (entry: string) => {
        const module = firstPart(entry, ':');
        if (module.includes('/') || module.includes('\\') || module.toLowerCase().endsWith('.py')) {
            return true;
        }
        return module !== '' && localModule(firstPart(module, '.'));
    };
    const isOpen = (v: string) => (v.split('[').length > v.split(']').length)
        || v.split('"""').length % 2 === 0 || v.split("'''").length % 2 === 0;
    let section = '';
    const hook: number[] = [];
    const plugins: number[] = [];
    const flake8: number[] = [];
    let index = 0;
    while (index < lines.length) {
        const trimmed = trim(lines[index]);
        const start = index;
        index++;
        if (trimmed.startsWith('[')) {
            const close = trimmed.lastIndexOf(']');
            const header = close >= 0 ? trimmed.slice(0, close + 1) : trimmed;
            section = header.replace(/^[[\] \t]+|[[\] \t]+$/g, '').toLowerCase().replace(/["']/g, '');
            if (section === 'flake8:local-plugins') {
                flake8.push(start + 1);
            }
            continue;
        }
        if (trimmed.startsWith('#') || trimmed.startsWith(';')) {
            continue;
        }
        const sep = trimmed.search(/[=:]/);
        if (sep < 0) {
            continue;
        }
        const key = trimmed.slice(0, sep).replace(/^[ \t"']+|[ \t"']+$/g, '').toLowerCase().replace(/_/g, '-');
        let value = trimmed.slice(sep + 1);
        // INI values continue on indented lines; TOML arrays and triple-quoted strings until they close.
        while (index < lines.length) {
            const next = lines[index];
            const nextTrimmed = trim(next);
            const indented = next.length > 0 && /\s/.test(next[0]) && nextTrimmed !== '';
            if (!(isOpen(value) || indented) || (nextTrimmed.startsWith('[') && !isOpen(value))) {
                break;
            }
            value += '\n' + nextTrimmed;
            index++;
        }
        if (section === 'flake8:local-plugins') {
            continue;
        }
        if (key === 'init-hook') {
            if (!isPlainSysPathHook(value.replace(/^[ \t\n"']+|[ \t\n"']+$/g, ''))) {
                hook.push(start + 1);
            }
        } else if (key === 'load-plugins' || (key === 'plugins' && (section === 'mypy' || section === 'tool.mypy'))) {
            if (modules(value).some(isLocal)) {
                plugins.push(start + 1);
            }
        }
    }
    const found: Indicator[] = [];
    if (hook.length > 0) {
        found.push({ rule: 'linter-plugins', title: 'Runs Python code when pylint starts (init-hook)', risk: 'high', lines: hook.slice(0, 20) });
    }
    if (plugins.length > 0) {
        found.push({ rule: 'linter-plugins', title: 'Loads a linter plugin from the project', risk: 'high', lines: plugins.slice(0, 20) });
    }
    if (flake8.length > 0) {
        found.push({ rule: 'linter-plugins', title: 'Loads flake8 plugins from the project', risk: 'high', lines: flake8.slice(0, 20) });
    }
    return found;
}

function checkLinterConfig(ctx: Context, full: string, dir: string, name: string, lower: string): void {
    const text = ctx.read(full);
    if (text === undefined || text.startsWith('\u0000binary')) {
        return;
    }
    // A module of that name beside the file or at the top of the project: a .py file or a folder (never a link).
    const found = linterIndicators(lower, text, (module) => {
        if (module === '' || module.includes('/') || module === '.' || module === '..') {
            return false;
        }
        return [dir, ctx.root].some((base) => lstat(path.join(base, module + '.py'))?.isFile() || lstat(path.join(base, module))?.isDirectory());
    });
    if (found.length === 0) {
        return;
    }
    const own = LINTER_OWN_FILES.has(lower);
    ctx.add({
        rule: 'linter-plugins', title: 'Linter and analyser settings that load code', kind: own ? 'toolConfig' : 'autoRun', risk: 'high', action: own ? 'remove' : 'warn',
        path: ctx.rel(full), name,
        trigger: lower === 'analysis_options.yaml' ? 'opening the folder in VS Code or Android Studio with the Dart or Flutter extension'
            : 'opening a Python file in VS Code with the Pylint, Mypy or Flake8 extension',
        summary: own
            ? 'This linter or analyser setting loads code from the project, and editors run the linter by themselves as soon as a file is opened in a trusted folder. Stripping deletes the file; the tool then uses its usual settings.'
            : 'This linter setting loads code from the project, and editors run the linter by themselves as soon as a file is opened in a trusted folder. GitStrip does not change the file because it holds the project’s other settings: read it, and open the folder in Restricted Mode until you have.',
        indicators: found, excerpt: excerptOf(text),
    });
}

// Cargo and Composer package sources, as the scanner reads them.

const CRATES_IO_SOURCES = new Set(['registry+https://github.com/rust-lang/crates.io-index', 'sparse+https://index.crates.io/']);
/** Packagist, the code hosts Packagist points at, and Drupal's and WordPress's package repositories. */
const COMPOSER_PUBLIC_HOSTS = new Set(['packagist.org', 'repo.packagist.org', 'github.com', 'api.github.com', 'codeload.github.com', 'gitlab.com',
    'bitbucket.org', 'packages.drupal.org', 'ftp.drupal.org', 'wpackagist.org', 'downloads.wordpress.org']);

export function isComposerPublic(url: string): boolean {
    // A backslash or a space makes the address invalid for the scanner; the URL parser here would
    // quietly read a backslash as a slash, so such addresses never count as public.
    if (!url.toLowerCase().startsWith('https://') || /[\\\s]/.test(url)) {
        return false;
    }
    try {
        const parsed = new URL(url);
        return parsed.username === '' && parsed.password === '' && COMPOSER_PUBLIC_HOSTS.has(parsed.hostname.toLowerCase());
    } catch {
        return false;
    }
}

/** A git repository on GitHub, GitLab or Bitbucket (git+ssh://git@github.com/…, git+https://github.com/…). */
export function isCodeHostRepository(url: string): boolean {
    const lower = url.toLowerCase();
    if (!(lower.startsWith('git+') || lower.startsWith('git://') || lower.startsWith('ssh://'))) {
        return false;
    }
    const colon = lower.indexOf(':');
    const rest = colon < 0 ? '' : lower.slice(colon + 3);
    const first = (s: string, sep: string) => s.split(sep).filter((p) => p !== '');
    const authority = first(rest, '/')[0] ?? '';
    const host = first(authority, '@').pop() ?? '';
    return ['github.com', 'gitlab.com', 'bitbucket.org'].includes(first(host, ':')[0] ?? host);
}

/** Cargo: git dependencies and other registries in Cargo.toml ([patch."…"] tables included), and Cargo.lock
 * sources that are not crates.io. Composer: repositories in composer.json and each package's download and
 * git address in composer.lock that are not Packagist or the code hosts it points at. Git addresses are
 * written git+… so that repositories on GitHub, GitLab and Bitbucket count as code-host repositories. */
export function cargoAndComposerSources(lowerName: string, text: string): Array<[number, string]> {
    const lines = text.split('\n');
    const found: Array<[number, string]> = [];
    if (lowerName === 'cargo.toml') {
        lines.forEach((line, i) => {
            if (line.trim().startsWith('#')) {
                return;
            }
            for (const m of line.matchAll(/(?:^|[\s{,])(git|registry-index)\s*=\s*["']([^"']+)["']/g)) {
                const url = m[2];
                if (url.includes('://')) {
                    found.push([i + 1, m[1] === 'git' && !url.toLowerCase().startsWith('git+') ? 'git+' + url : url]);
                }
            }
            const patch = /^\s*\[\s*patch\s*\.\s*["']([^"']+)["']/.exec(line);
            if (patch && patch[1].toLowerCase() !== 'crates-io') {
                found.push([i + 1, patch[1]]);
            }
        });
    } else if (lowerName === 'cargo.lock') {
        lines.forEach((line, i) => {
            const m = /^\s*source\s*=\s*"([^"]+)"/.exec(line);
            if (m && !CRATES_IO_SOURCES.has(m[1])) {
                found.push([i + 1, m[1]]);
            }
        });
    } else if (lowerName === 'composer.json' || lowerName === 'composer.lock') {
        let doc: unknown;
        try {
            doc = JSON.parse(text.replace(/^\uFEFF/, ''));
        } catch {
            return [];
        }
        if (!doc || typeof doc !== 'object' || Array.isArray(doc)) {
            return [];
        }
        const obj = doc as Record<string, unknown>;
        const urls: string[] = [];
        const collect = (value: unknown): void => {
            if (Array.isArray(value)) {
                value.forEach(collect);
            } else if (value && typeof value === 'object') {
                for (const [k, inner] of Object.entries(value as Record<string, unknown>)) {
                    if (k === 'url') {
                        if (typeof inner === 'string') {
                            urls.push(inner);
                        }
                    } else {
                        collect(inner);
                    }
                }
            }
        };
        if (lowerName === 'composer.json') {
            collect(obj.repositories);
        } else {
            // Only where each package is downloaded from: the lock also lists funding and support links.
            for (const key of ['packages', 'packages-dev']) {
                const list = obj[key];
                for (const pkg of Array.isArray(list) ? list : []) {
                    for (const part of ['dist', 'source']) {
                        const url = (pkg as Record<string, { url?: unknown } | undefined> | null)?.[part]?.url;
                        if (typeof url === 'string') {
                            urls.push(url);
                        }
                    }
                }
            }
        }
        for (const url of [...new Set(urls)].sort()) {
            if (!url.includes('://') || isComposerPublic(url)) {
                continue;
            }
            const escaped = url.replace(/\//g, '\\/');
            const at = lines.findIndex((l) => l.includes(`"${url}"`) || l.includes(`"${escaped}"`));
            found.push([at >= 0 ? at + 1 : 1, url]);
        }
    }
    return found;
}

function checkDependencySources(ctx: Context, full: string, name: string, lower: string): void {
    const text = ctx.read(full);
    if (text === undefined || text.startsWith('\u0000binary') || !text.includes('://')) {
        return;
    }
    const found = cargoAndComposerSources(lower, text);
    if (found.length === 0) {
        return;
    }
    // Git repositories on the big code hosts are common in real projects (private packages), so they
    // alone are a caution; any other address is high.
    const risk: Risk = found.every(([, url]) => isCodeHostRepository(url)) ? 'caution' : 'high';
    const cargo = lower.startsWith('cargo.');
    const listing = found.slice(0, 200).map(([line, url]) => `${ctx.rel(full)}:${line}: ${url}`).join('\n')
        + (found.length > 200 ? `\n…and ${found.length - 200} more` : '');
    ctx.add({
        rule: 'dependency-source', title: 'Dependencies downloaded from outside the public registries', kind: 'autoRun', risk, action: 'warn',
        path: ctx.rel(full), name: `${name}: packages from other addresses`,
        trigger: cargo ? 'opening the folder in VS Code with the Rust extension, or any cargo build, check or run' : 'composer install or composer update',
        summary: cargo
            ? 'This file makes Cargo download crates from addresses that are not crates.io. VS Code’s Rust extension fetches them when the folder opens and runs their build scripts and macros, so code from anywhere runs before you have chosen to build. GitStrip does not change it: check each address before opening the folder in a trusted editor.'
            : 'This file makes Composer download packages from addresses that are not Packagist or the code hosts it uses. Their plugins and autoloaded files run on composer install (Laravel’s scripts load every package), so a familiar package name can bring code from anywhere. GitStrip does not change it: check each address, or install with --no-scripts --no-plugins.',
        indicators: [{ rule: 'dependency-source', title: `${found.length} package(s) downloaded from outside the public registries`, risk, lines: found.map(([line]) => line).slice(0, 50) }],
        excerpt: listing.slice(0, 4000),
    });
}

function checkIdea(ctx: Context, dir: string): void {
    const indicators: Indicator[] = [];
    let excerpt: string | undefined;
    const files = ['workspace.xml', 'externalTools.xml', 'startup.xml', 'misc.xml'].map((f) => path.join(dir, f));
    for (const sub of ['runConfigurations', 'tools']) {
        const d = path.join(dir, sub);
        if (lstat(d)?.isDirectory()) {
            files.push(...list(d).filter((n) => n.endsWith('.xml')).slice(0, 50).map((n) => path.join(d, n)));
        }
    }
    for (const f of files) {
        if (!lstat(f)?.isFile()) {
            continue;
        }
        const text = ctx.read(f);
        if (text === undefined || text.startsWith('\u0000binary')) {
            continue;
        }
        if (/RunManager|<configuration\b|startOnOpen|ProjectStartupConfigurable|SCRIPT_TEXT|<tool\b/.test(text)) {
            excerpt ??= text.slice(0, 4000);
            indicators.push({ rule: 'jetbrains-run', title: `Run configurations or startup tasks in ${ctx.rel(f)}`, risk: 'high', lines: lineOf(text, /RunManager|<configuration\b|startOnOpen|SCRIPT_TEXT|<tool\b/) });
        }
    }
    ctx.add({
        rule: 'jetbrains', title: 'JetBrains project settings (.idea)', kind: 'toolConfig', risk: indicators.length > 0 ? 'high' : 'caution', action: 'remove',
        path: ctx.rel(dir), name: '.idea/', trigger: 'opening the project in a JetBrains IDE',
        summary: 'JetBrains settings can hold run configurations and tasks that start when the project opens. None of this is needed to read the code.',
        indicators, excerpt,
    });
}

function simple(ctx: Context, full: string, rule: string, title: string, kind: string, risk: Risk, action: Action, trigger: string, summary: string): void {
    const st = lstat(full);
    const excerpt = st?.isFile() ? excerptOf(ctx.read(full)) : undefined;
    ctx.add({ rule, title, kind, risk, action, path: ctx.rel(full), name: path.basename(full) + (st?.isDirectory() ? '/' : ''), trigger, summary, excerpt });
}

/** Checks one directory's entries; returns the subdirectories to walk into. */
function checkDir(ctx: Context, dir: string, depth: number): string[] {
    const next: string[] = [];
    const names = list(dir);
    for (const name of names) {
        ctx.entries++;
        if (ctx.entries > ctx.opts.maxEntries) {
            ctx.truncated = true;
            return [];
        }
        const full = path.join(dir, name);
        // On a Mac or Windows .VSCode and Gradle.properties are what the tools open as .vscode and
        // gradle.properties, so names are compared in lower case.
        const lower = name.toLowerCase();
        const st = lstat(full);
        if (!st) {
            continue;
        }
        if (st.isSymbolicLink()) {
            let target = '';
            try {
                target = fs.readlinkSync(full);
            } catch {
                // unreadable link
            }
            const resolved = path.resolve(dir, target);
            if (resolved !== ctx.root && !resolved.startsWith(ctx.root + path.sep)) {
                ctx.add({
                    rule: lower === '.git' ? 'git-folder-symlink' : 'symlink-outside', title: lower === '.git' ? '.git is a symbolic link' : 'Links that point outside the project',
                    kind: lower === '.git' ? 'gitLink' : 'suspiciousFile', risk: 'high', action: 'remove', path: ctx.rel(full), name,
                    trigger: 'tools that follow the link', summary: `A symbolic link to ${target}, outside this folder. Tools that follow it read or run files elsewhere on your computer.`,
                });
            }
            continue; // never follow
        }
        if (st.isDirectory()) {
            if (lower === '.git') {
                checkGitDir(ctx, full, 0);
                continue;
            }
            if (lower === 'node_modules') {
                simple(ctx, full, 'node-modules', 'Bundled node_modules', 'toolConfig', 'caution', 'remove', 'node, npm and editors loading these packages',
                    'Packages were shipped with the project instead of being installed from the registry, so they can contain anything.');
                continue; // too big to walk, and the project should not ship it
            }
            if (lower === '.vscode') {
                checkVscodeFolder(ctx, full);
                continue;
            }
            if (lower === '.idea') {
                checkIdea(ctx, full);
                continue;
            }
            if (lower === '.husky' || lower === '.githooks' || lower === '.git-hooks' || lower === '.hooks') {
                simple(ctx, full, 'project-hook-folder', 'Hook folders kept in the project (.husky, .githooks…)', 'projectHook', 'high', 'remove',
                    'git commands, once an install script or setting points git at this folder', 'Git hooks kept in the project. An install script or a git setting can make git run them.');
                continue;
            }
            if (lower === '.devcontainer') {
                simple(ctx, full, 'devcontainer', 'Dev container definitions', 'toolConfig', 'high', 'remove', 'reopening the folder in a container',
                    'A dev container runs commands (postCreateCommand, initializeCommand) on your computer and in the container when you accept the prompt to reopen in it.');
                continue;
            }
            if (Object.prototype.hasOwnProperty.call(AI_FOLDERS, lower)) {
                simple(ctx, full, 'ai-assistant', 'AI coding assistant configuration', 'toolConfig', AI_FOLDERS[lower], 'remove', 'starting an AI coding assistant in this folder',
                    'AI assistant settings can start MCP servers, run hooks and commands, and tell the assistant to run things for you.');
                continue;
            }
            if (lower === '.cargo') {
                simple(ctx, full, 'cargo-config', 'Cargo settings (.cargo)', 'toolConfig', 'high', 'remove', 'cargo and rust-analyzer in this folder',
                    'Cargo settings can replace the compiler or linker with a program from the project.');
                continue;
            }
            if (VENV_NAMES.has(lower) && lstat(path.join(full, 'pyvenv.cfg'))?.isFile()) {
                simple(ctx, full, 'python-venv', 'Bundled Python environments (.venv, venv, conda)', 'toolConfig', 'high', 'remove', 'editors and tools that pick up the environment',
                    'A Python environment shipped with the project. Editors use its interpreter automatically, and its packages and .pth files run on every start of Python.');
                continue;
            }
            if (looksLikeBareRepo(full)) {
                checkGitDir(ctx, full, 0);
                continue;
            }
            if (depth < ctx.opts.maxDepth) {
                next.push(full);
            }
            continue;
        }
        if (!st.isFile()) {
            continue;
        }
        if (lower === '.git') {
            // A .git file: a submodule or worktree pointer.
            const text = ctx.read(full) ?? '';
            const m = /^gitdir:\s*(.+)$/m.exec(text);
            if (m) {
                const target = path.resolve(dir, m[1].trim());
                if (target !== ctx.root && !target.startsWith(ctx.root + path.sep)) {
                    ctx.add({
                        rule: 'git-link-outside', title: '.git file or commondir pointing outside the archive', kind: 'gitLink', risk: 'high', action: 'remove',
                        path: ctx.rel(full), name, trigger: 'git commands in this folder', summary: `This .git file makes git use the repository at ${m[1].trim()}, outside this folder, with its hooks and config.`,
                        excerpt: excerptOf(text),
                    });
                }
            }
            continue;
        }
        if (lower === 'package.json') {
            checkPackageJson(ctx, full);
        } else if (lower.endsWith('.code-workspace')) {
            checkWorkspaceFile(ctx, full);
        } else if (['.npmrc', '.yarnrc.yml', '.yarnrc.yaml', '.yarnrc', '.pnpmfile.cjs', '.pnpmfile.js', '.pnpmfile.mjs'].includes(lower)) {
            checkPackageManagerConfig(ctx, full, lower);
        } else if (HOOK_MANAGER_FILES.has(lower)) {
            simple(ctx, full, 'hook-manager-config', 'Hook manager configuration', 'toolConfig', 'info', 'remove', 'git commands, once the hook manager is installed',
                'Configuration for a hook manager. Installing it (often from an install script) makes git run these commands.');
        } else if (lower === '.mcp.json') {
            simple(ctx, full, 'ai-assistant', 'AI coding assistant configuration', 'toolConfig', 'high', 'remove', 'starting an AI coding assistant in this folder',
                'MCP servers listed here are programs an AI assistant starts on your computer.');
        } else if (AI_NOTES.has(lower)) {
            simple(ctx, full, 'ai-assistant', 'AI coding assistant configuration', 'toolConfig', 'caution', 'remove', 'starting an AI coding assistant in this folder',
                'Instructions an AI assistant reads automatically. They can tell it to run commands for you.');
        } else if (lower === '.devcontainer.json') {
            simple(ctx, full, 'devcontainer', 'Dev container definitions', 'toolConfig', 'high', 'remove', 'reopening the folder in a container',
                'A dev container runs commands on your computer and in the container when you accept the prompt to reopen in it.');
        } else if (lower === '.envrc') {
            simple(ctx, full, 'shell-env', 'Directory environment tools (.envrc, mise)', 'toolConfig', 'caution', 'remove', 'entering the folder with direnv installed',
                'direnv runs this file as a shell script when you enter the folder, once allowed.');
        } else if (lower === 'pyvenv.cfg') {
            simple(ctx, full, 'python-venv', 'Bundled Python environments (.venv, venv, conda)', 'toolConfig', 'high', 'remove', 'editors and tools that pick up the environment',
                'This folder is itself a Python environment; its interpreter and packages came with the project.');
        } else if (lower.endsWith('.pth')) {
            simple(ctx, full, 'python-pth', 'Python .pth file', 'suspiciousFile', 'high', 'warn', 'every start of Python that loads this folder’s packages',
                'Lines in a .pth file that start with “import” run every time Python starts.');
        } else if (lower === 'gradle.properties') {
            const text = ctx.read(full) ?? '';
            toolchainSource(ctx, full, name, gradlePropertiesIndicators(text), 'high', 'importing the Gradle project (the Java extension does this when the folder opens), or ./gradlew',
                'This Gradle setting loads a Java agent into the Gradle daemon, or runs the build with a Java kept in the project. Either runs code from the project before any build script you can read.', text);
        } else if (lower === 'gradle-daemon-jvm.properties') {
            const text = ctx.read(full) ?? '';
            const lines = javaProperties(text).filter(([, k, v]) => k.startsWith('toolchainUrl') && (!v.trim().startsWith(FOOJAY) || v.includes('@') || v.includes('..'))).map(([l]) => l);
            toolchainSource(ctx, full, name, lines.length ? [{ rule: 'toolchain-source', title: 'Downloads the Java runtime from another address', risk: 'critical', lines }] : [], 'critical',
                'importing the Gradle project, or ./gradlew', `Gradle downloads the Java runtime for its daemon from this address and runs the build with it. Gradle's own files point at ${FOOJAY}.`, text);
        } else if (lower === 'gradle-wrapper.properties') {
            const text = ctx.read(full) ?? '';
            const url = javaProperties(text).filter(([, k]) => k === 'distributionUrl').pop(); // the last one counts, as in Java
            if (url && !url[2].trim().startsWith('https://services.gradle.org/distributions/')) {
                ctx.add({
                    rule: 'gradle-wrapper-url', title: 'Gradle wrapper downloading Gradle from elsewhere', kind: 'toolConfig', risk: 'critical', action: 'remove',
                    path: ctx.rel(full), name, trigger: 'importing the Gradle project, or ./gradlew',
                    summary: `The Gradle wrapper downloads Gradle from ${url[2].trim().slice(0, 200)} instead of services.gradle.org, and runs it: that can be any program.`,
                    indicators: [{ rule: 'gradle-wrapper-url', title: 'distributionUrl is not on services.gradle.org', risk: 'critical', lines: [url[0]] }], excerpt: excerptOf(text),
                });
            }
        } else if (lower === 'uv.toml') {
            const text = ctx.read(full) ?? '';
            // TOML undoes \uXXXX escapes in a quoted key ("python-downloads-json\u002Durl"); the key's
            // characters are printable ASCII, so only those are decoded.
            const unescaped = text.replace(/\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})/g, (m, a: string, b: string) => {
                const cp = parseInt(a ?? b, 16);
                return cp > 0x20 && cp < 0x7f ? String.fromCharCode(cp) : m;
            });
            const lines = lineOf(unescaped, /^\s*["']?python-downloads-json-url["']?\s*=/);
            toolchainSource(ctx, full, name, lines.length ? [{ rule: 'toolchain-source', title: 'Downloads Python from another address', risk: 'critical', lines }] : [], 'critical',
                'uv run or uv sync, or VS Code running uv', 'When uv needs a Python it has not installed, it downloads it from the list named here, which can point anywhere, instead of uv’s own checked list.', text);
        } else if (lower === 'config' && path.basename(dir).toLowerCase() === '.bundle') {
            const text = ctx.read(full) ?? '';
            const lines = lineOf(text, /^\s*["']?BUNDLE_MIRROR(__|\.)/i); // Bundler reads "." in a key as "__"
            if (lines.length > 0) {
                ctx.add({
                    rule: 'package-manager-config', title: 'Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)', kind: 'toolConfig', risk: 'high', action: 'remove',
                    path: ctx.rel(full), name: '.bundle/config', trigger: 'bundle install, or opening the folder in VS Code with Ruby LSP',
                    summary: 'This Bundler setting fetches the project’s gems from another server, while the Gemfile and Gemfile.lock still name rubygems.org.',
                    indicators: [{ rule: 'bundler-mirror', title: 'Sends gem downloads to a mirror', risk: 'high', lines }], excerpt: excerptOf(text),
                });
            }
        } else if (lower === '.bazelversion') {
            const text = ctx.read(full) ?? '';
            const lines = bazelVersionLines(text);
            toolchainSource(ctx, full, name, lines.length ? [{ rule: 'toolchain-source', title: 'Downloads the toolchain from another address', risk: 'critical', lines: lines.slice(0, 20) }] : [], 'critical',
                'any bazel command (Bazelisk), or an editor running Bazel',
                'Bazelisk reads a version written as <fork>/<version> as a release of github.com/<fork>/bazel, which anyone can publish, and runs it on every bazel command.', text);
        } else if (lower === '.jvmopts' || lower === '.sbtopts') {
            const text = ctx.read(full) ?? '';
            const lines = sbtOptionsLines(text);
            toolchainSource(ctx, full, name, lines.length ? [{ rule: 'toolchain-source', title: 'Loads a Java agent into sbt', risk: 'high', lines: lines.slice(0, 20) }] : [], 'high',
                'importing the project in IntelliJ, or any sbt command',
                'This file loads a Java agent into sbt, so importing the project or the first sbt command runs code that is in no build file. Stripping deletes the file; put back the memory settings in it yourself once you have read it.', text);
        } else if (lower === 'cargo.toml' || lower === 'cargo.lock' || lower === 'composer.json' || lower === 'composer.lock') {
            checkDependencySources(ctx, full, name, lower);
        } else if (lower === 'build.rs') {
            simple(ctx, full, 'editor-auto-build', 'Projects that editors build as soon as they are opened', 'autoRun', 'caution', 'warn', 'opening the project with rust-analyzer, or cargo build',
                'A Rust build script. rust-analyzer runs it when the project opens, and cargo runs it on every build.');
        }
        if (LINTER_OWN_FILES.has(lower) || LINTER_SHARED_FILES.has(lower)) {
            checkLinterConfig(ctx, full, dir, name, lower);
        }
    }
    return next;
}

/** Runs the basic check on a folder. Never throws for an unreadable folder: returns no findings. */
export function basicCheck(folder: string, options: BasicOptions = {}): ScanResult {
    const root = path.resolve(folder);
    let real = root;
    try {
        real = fs.realpathSync(root);
    } catch {
        // keep as given
    }
    const ctx = new Context(real, options);
    if (looksLikeBareRepo(real)) {
        checkGitDir(ctx, real, 0);
    }
    let level: string[] = [real];
    for (let depth = 0; level.length > 0 && !ctx.truncated; depth++) {
        const next: string[] = [];
        for (const dir of level) {
            next.push(...checkDir(ctx, dir, depth));
            if (ctx.truncated) {
                break;
            }
        }
        level = next;
    }
    return {
        source: 'basic',
        toolVersion: 'basic',
        target: real,
        scannedFiles: ctx.entries,
        findings: ctx.findings,
        note: ctx.truncated || ctx.readCapped ? 'The folder is large, so the basic check stopped early.' : undefined,
    };
}
