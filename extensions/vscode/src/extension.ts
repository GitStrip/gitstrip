// GitStrip for VS Code: warns, before you trust a folder, when it would run code by itself.
// Warn only: it never deletes, moves or blocks anything. Cleaning is GitStrip's job, on a copy.

import { execFile } from 'node:child_process';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as vscode from 'vscode';
import { basicCheck } from './basicCheck';
import { detailsHtml } from './details';
import { decide, Finding, fingerprint, isUrgent, NEEDS_A_STEP, modalSummary, plainLine, resolveFindingFile, ScanResult, sortFindings } from './model';
import { APP_PATH, findScanner, RunHandle, runScanner, ScanError } from './scanner';
import { compareSemver, downloadVerified, fetchManifest, UpdateManifest } from './updates';

const KNOWN_KEY = 'gitstrip.knownProjects';
const LAST_UPDATE_KEY = 'gitstrip.lastUpdateCheck';
const DAY_MS = 24 * 60 * 60 * 1000;

type FolderState =
    | { state: 'checking' }
    | { state: 'done'; result: ScanResult; known: boolean; fingerprint: string };

let ctx: vscode.ExtensionContext;
let statusItem: vscode.StatusBarItem;
let diagnostics: vscode.DiagnosticCollection;
let detailsPanel: vscode.WebviewPanel | undefined;
const states = new Map<string, FolderState>(); // keyed by real path
const diagnosticFiles = new Map<string, vscode.Uri[]>();
const running = new Map<string, RunHandle>();
const generation = new Map<string, number>();

/**
 * Reads one of the extension's own settings from the user's settings or the default only.
 * The settings are application or machine scoped, so VS Code already ignores a project's
 * .vscode/settings.json for them; this reads only the user value as a second guard.
 */
function setting<T>(key: string, fallback: T): T {
    const info = vscode.workspace.getConfiguration('gitstrip').inspect<T>(key);
    const value = info?.globalValue ?? info?.defaultValue;
    return value === undefined ? fallback : value;
}

function realPath(p: string): string {
    try {
        return fs.realpathSync(p);
    } catch {
        return path.resolve(p);
    }
}

function knownProjects(): Record<string, string> {
    const v = ctx.globalState.get<Record<string, string>>(KNOWN_KEY);
    return v && typeof v === 'object' ? v : {};
}

function appInstalled(): boolean {
    if (process.platform !== 'darwin') {
        return false;
    }
    try {
        return fs.statSync(APP_PATH).isDirectory();
    } catch {
        return false;
    }
}

export function activate(context: vscode.ExtensionContext): void {
    ctx = context;
    diagnostics = vscode.languages.createDiagnosticCollection('gitstrip');
    statusItem = vscode.window.createStatusBarItem('gitstrip.status', vscode.StatusBarAlignment.Left, 100);
    statusItem.name = 'GitStrip';
    statusItem.command = 'gitstrip.showDetails';
    context.subscriptions.push(diagnostics, statusItem);

    context.subscriptions.push(
        vscode.commands.registerCommand('gitstrip.checkAgain', async () => {
            const folders = fileFolders();
            if (folders.length === 0) {
                void vscode.window.showInformationMessage('GitStrip: open a folder first, or use “GitStrip: Check a Folder…”.');
                return;
            }
            for (const f of folders) {
                await checkFolder(f, { explicit: true });
            }
        }),
        vscode.commands.registerCommand('gitstrip.checkFolder', async () => {
            const picked = await vscode.window.showOpenDialog({ canSelectFolders: true, canSelectFiles: false, canSelectMany: false, openLabel: 'Check with GitStrip' });
            if (picked?.[0]) {
                await checkFolder(picked[0].fsPath, { explicit: true, alwaysShowDetails: true });
            }
        }),
        vscode.commands.registerCommand('gitstrip.showDetails', (folder?: string) => showDetails(typeof folder === 'string' ? folder : undefined)),
        vscode.commands.registerCommand('gitstrip.forgetKnownProjects', async () => {
            await ctx.globalState.update(KNOWN_KEY, {});
            void vscode.window.showInformationMessage('GitStrip has forgotten every known project. It will warn about them again.');
            for (const f of fileFolders()) {
                void checkFolder(f, { explicit: false });
            }
        }),
        vscode.commands.registerCommand('gitstrip.checkForUpdates', () => checkForUpdates(true)),
        vscode.workspace.onDidChangeWorkspaceFolders((e) => {
            for (const removed of e.removed) {
                const key = realPath(removed.uri.fsPath);
                running.get(key)?.cancel();
                states.delete(key);
                clearDiagnostics(key);
            }
            if (setting('enabled', true)) {
                for (const added of e.added) {
                    if (added.uri.scheme === 'file') {
                        void checkFolder(added.uri.fsPath, { explicit: false });
                    }
                }
            }
            updateStatus();
        }),
    );

    updateStatus();
    if (setting('enabled', true)) {
        for (const f of fileFolders()) {
            void checkFolder(f, { explicit: false });
        }
    }
    void checkForUpdates(false);
}

export function deactivate(): void {
    for (const r of running.values()) {
        r.cancel();
    }
}

function fileFolders(): string[] {
    return (vscode.workspace.workspaceFolders ?? []).filter((f) => f.uri.scheme === 'file').map((f) => f.uri.fsPath);
}

async function scan(folder: string, key: string): Promise<ScanResult> {
    const avoid = fileFolders().map(realPath).concat(key);
    const scanner = findScanner(setting('scannerPath', ''), process.env.PATH, avoid);
    if (!scanner) {
        const basic = basicCheck(folder);
        return { ...basic, note: basic.note ? `gitstrip-scan was not found; ${basic.note}` : 'gitstrip-scan was not found' };
    }
    const timeout = Math.max(5, Math.min(3600, Number(setting('scanTimeoutSeconds', 120)) || 120)) * 1000;
    const handle = runScanner(scanner, folder, timeout);
    running.set(key, handle);
    try {
        return await handle.promise;
    } catch (err) {
        const why = err instanceof ScanError ? err.message : String(err);
        const basic = basicCheck(folder);
        return { ...basic, note: basic.note ? `${why}; ${basic.note}` : why };
    } finally {
        if (running.get(key) === handle) {
            running.delete(key);
        }
    }
}

async function checkFolder(folder: string, opts: { explicit: boolean; alwaysShowDetails?: boolean }): Promise<void> {
    const key = realPath(folder);
    running.get(key)?.cancel();
    const gen = (generation.get(key) ?? 0) + 1;
    generation.set(key, gen);
    states.set(key, { state: 'checking' });
    updateStatus();

    const result = await scan(folder, key);
    if (generation.get(key) !== gen) {
        return; // a newer check of this folder has started
    }
    const fp = fingerprint(result.findings);
    const known = knownProjects()[key] === fp && result.findings.length > 0;
    states.set(key, { state: 'done', result, known, fingerprint: fp });
    publishDiagnostics(key, result);
    updateStatus();

    const name = path.basename(key);
    const decision = decide(result.findings);
    if (opts.alwaysShowDetails) {
        showDetails(key);
    }
    if (decision === 'clean') {
        if (opts.explicit) {
            const basic = result.source === 'basic' ? ' This was a basic check; GitStrip for macOS does the full one.' : '';
            void vscode.window.showInformationMessage(`GitStrip: nothing in “${name}” would run by itself.${basic}`);
        }
        return;
    }
    if (known && !opts.explicit) {
        return;
    }
    if (decision === 'modal') {
        await warnModal(key, result, fp, known);
    } else {
        await notifyMinor(key, result);
    }
}

async function warnModal(key: string, result: ScanResult, fp: string, known: boolean): Promise<void> {
    const name = path.basename(key);
    const summary = modalSummary(result, name);
    const [first, ...rest] = summary.split('\n\n');
    let detail = rest.join('\n\n');
    if (vscode.workspace.isTrusted && fileFolders().some((f) => realPath(f) === key)) {
        detail += '\n\nYou have already trusted this folder. Use “Workspaces: Manage Workspace Trust” to put it back in Restricted Mode.';
    }
    if (known) {
        detail += '\n\nYou marked this as a project you know, and nothing has changed since.';
    }
    const buttons = ['Show Details'];
    if (appInstalled()) {
        buttons.push('Open in GitStrip');
    }
    if (!known) {
        buttons.push('I Know This Project');
    }
    const choice = await vscode.window.showWarningMessage(first, { modal: true, detail }, ...buttons);
    await handleChoice(choice, key, fp);
}

async function notifyMinor(key: string, result: ScanResult): Promise<void> {
    const name = path.basename(key);
    const sorted = sortFindings(result.findings);
    const inArchives = sorted.filter((f) => f.container !== '').length;
    const history = sorted.filter((f) => f.kind === 'gitHistory').length;
    const parts: string[] = [];
    if (inArchives > 0) {
        parts.push(`${inArchives} inside archives (do not extract them here)`);
    }
    if (history > 0) {
        parts.push(`${history} on other branches (they would arrive if you switched branch)`);
    }
    const needStep = sorted.filter((f) => f.container === '' && f.kind !== 'gitHistory' && f.rule in NEEDS_A_STEP);
    for (const rule of Object.keys(NEEDS_A_STEP)) {
        const n = needStep.filter((f) => f.rule === rule).length;
        if (n > 0) {
            parts.push(rule === 'devcontainer'
                ? `${n} dev container${n === 1 ? '' : 's'} (runs only if you choose “Reopen in Container”)`
                : `${n} bundled node_modules folder${n === 1 ? '' : 's'} (runs only if you run the project, its scripts or tests)`);
        }
    }
    const other = sorted.length - inArchives - history - needStep.length;
    if (other > 0) {
        parts.push(`${other} to read`);
    }
    const buttons = ['Show Details'];
    if (appInstalled()) {
        buttons.push('Open in GitStrip');
    }
    const choice = await vscode.window.showWarningMessage(
        `GitStrip found ${sorted.length} item${sorted.length === 1 ? '' : 's'} in “${name}” that cannot run just by opening it: ${parts.join(', ')}.`, ...buttons);
    await handleChoice(choice, key, undefined);
}

async function handleChoice(choice: string | undefined, key: string, fp: string | undefined): Promise<void> {
    if (choice === 'Show Details') {
        showDetails(key);
    } else if (choice === 'Open in GitStrip') {
        execFile('/usr/bin/open', ['-a', APP_PATH, key], (err) => {
            if (err) {
                void vscode.window.showErrorMessage(`GitStrip could not be opened: ${err.message}`);
            }
        });
    } else if (choice === 'I Know This Project' && fp) {
        const confirm = await vscode.window.showWarningMessage(
            `Only do this for a project you wrote or fully trust, such as GitStrip itself.`,
            { modal: true, detail: 'GitStrip will stop warning about this folder while the same items are found. If anything changes (a new hook, task or script appears), it warns again. This is stored in your editor, never in the project. Use “GitStrip: Forget Known Projects” to undo it.' },
            'I Know This Project');
        if (confirm === 'I Know This Project') {
            await ctx.globalState.update(KNOWN_KEY, { ...knownProjects(), [key]: fp });
            const s = states.get(key);
            if (s?.state === 'done') {
                states.set(key, { ...s, known: true });
            }
            updateStatus();
        }
    }
}

function clearDiagnostics(key: string): void {
    for (const uri of diagnosticFiles.get(key) ?? []) {
        diagnostics.delete(uri);
    }
    diagnosticFiles.delete(key);
}

function publishDiagnostics(key: string, result: ScanResult): void {
    clearDiagnostics(key);
    const byFile = new Map<string, vscode.Diagnostic[]>();
    for (const f of result.findings) {
        const file = resolveFindingFile(key, f);
        if (!file) {
            continue;
        }
        const line = Math.max(0, (f.indicators.find((i) => i.lines.length > 0)?.lines[0] ?? 1) - 1);
        const severity = isUrgent(f) && (f.risk === 'critical' || f.risk === 'high')
            ? vscode.DiagnosticSeverity.Error
            : f.risk === 'info' ? vscode.DiagnosticSeverity.Information : vscode.DiagnosticSeverity.Warning;
        const d = new vscode.Diagnostic(new vscode.Range(line, 0, line, Number.MAX_SAFE_INTEGER), diagnosticMessage(f), severity);
        d.source = 'GitStrip';
        d.code = f.rule;
        const list = byFile.get(file) ?? [];
        list.push(d);
        byFile.set(file, list);
    }
    const uris: vscode.Uri[] = [];
    for (const [file, list] of byFile) {
        const uri = vscode.Uri.file(file);
        diagnostics.set(uri, list);
        uris.push(uri);
    }
    diagnosticFiles.set(key, uris);
}

function diagnosticMessage(f: Finding): string {
    const ind = f.indicators.slice(0, 3).map((i) => i.title).join('; ');
    return `${plainLine(f)}${ind ? ` (${ind})` : ''}. Do not run git, npm or tasks here; clean it with GitStrip.`;
}

function updateStatus(): void {
    const all = [...states.values()];
    if (all.length === 0) {
        statusItem.hide();
        return;
    }
    statusItem.backgroundColor = undefined;
    if (all.some((s) => s.state === 'checking')) {
        statusItem.text = '$(sync~spin) GitStrip: checking';
        statusItem.tooltip = 'GitStrip is checking this folder for things that run by themselves.';
    } else {
        const done = all.filter((s): s is Extract<FolderState, { state: 'done' }> => s.state === 'done');
        const unknownUrgent = done.filter((s) => !s.known).reduce((n, s) => n + s.result.findings.filter(isUrgent).length, 0);
        const minor = done.filter((s) => !s.known).reduce((n, s) => n + s.result.findings.filter((f) => !isUrgent(f)).length, 0);
        const basic = done.some((s) => s.result.source === 'basic') ? ' (basic check)' : '';
        if (unknownUrgent > 0) {
            statusItem.text = `$(shield) GitStrip: ${unknownUrgent} warning${unknownUrgent === 1 ? '' : 's'}`;
            statusItem.tooltip = `Things in this folder can run code by themselves${basic}. Do not trust the folder. Click for details.`;
            statusItem.backgroundColor = new vscode.ThemeColor('statusBarItem.errorBackground');
        } else if (done.some((s) => s.known)) {
            statusItem.text = '$(shield) GitStrip: known project';
            statusItem.tooltip = `You marked this as a project you know; nothing has changed since${basic}. Click for details.`;
        } else if (minor > 0) {
            statusItem.text = `$(shield) GitStrip: ${minor} to read`;
            statusItem.tooltip = `Nothing here runs just by opening it, but there are items to read${basic}. Click for details.`;
            statusItem.backgroundColor = new vscode.ThemeColor('statusBarItem.warningBackground');
        } else {
            statusItem.text = '$(shield) GitStrip: clean';
            statusItem.tooltip = `Nothing here would run by itself${basic}. Click for details.`;
        }
    }
    statusItem.show();
}

function showDetails(folder?: string): void {
    const key = folder ? realPath(folder) : [...states.keys()].find((k) => states.get(k)?.state === 'done');
    const s = key ? states.get(key) : undefined;
    if (!key || s?.state !== 'done') {
        void vscode.window.showInformationMessage(s?.state === 'checking' ? 'GitStrip is still checking.' : 'GitStrip has not checked a folder yet.');
        return;
    }
    if (!detailsPanel) {
        detailsPanel = vscode.window.createWebviewPanel('gitstrip.details', 'GitStrip', vscode.ViewColumn.Active, {
            enableScripts: false,
            enableCommandUris: false,
            enableForms: false,
            localResourceRoots: [],
        });
        detailsPanel.onDidDispose(() => {
            detailsPanel = undefined;
        });
    }
    detailsPanel.title = `GitStrip: ${path.basename(key)}`;
    detailsPanel.webview.html = detailsHtml(s.result, key, detailsPanel.webview.cspSource);
    detailsPanel.reveal();
}

async function checkForUpdates(manual: boolean): Promise<void> {
    if (!manual) {
        if (!setting('checkForUpdates', true)) {
            return;
        }
        const last = ctx.globalState.get<number>(LAST_UPDATE_KEY) ?? 0;
        if (Date.now() - last < DAY_MS) {
            return;
        }
    }
    await ctx.globalState.update(LAST_UPDATE_KEY, Date.now());
    const current = String(ctx.extension.packageJSON.version ?? '0.0.0');
    let asset: UpdateManifest | undefined;
    try {
        asset = await fetchManifest();
    } catch (err) {
        if (manual) {
            void vscode.window.showErrorMessage(`GitStrip could not check for updates: ${(err as Error).message}`);
        }
        return;
    }
    if (!asset || compareSemver(asset.version, current) <= 0) {
        if (manual) {
            void vscode.window.showInformationMessage(`The GitStrip extension is up to date (${current}).`);
        }
        return;
    }
    const choice = await vscode.window.showInformationMessage(`GitStrip extension ${asset.version} is available.`, 'Update', 'Release Notes');
    if (choice === 'Release Notes') {
        void vscode.env.openExternal(vscode.Uri.parse('https://github.com/GitStrip/gitstrip/releases'));
        return;
    }
    if (choice !== 'Update') {
        return;
    }
    const chosen = asset;
    let file: string | undefined;
    try {
        file = await vscode.window.withProgress(
            { location: vscode.ProgressLocation.Notification, title: `Downloading GitStrip extension ${chosen.version}…` },
            () => downloadVerified(chosen));
        await vscode.commands.executeCommand('workbench.extensions.installExtension', vscode.Uri.file(file));
        // Installed: the downloaded copy and its private folder are no longer needed.
        fs.rmSync(path.dirname(file), { recursive: true, force: true });
        file = undefined;
        const reload = await vscode.window.showInformationMessage(`GitStrip extension ${chosen.version} is installed. Reload the window to use it.`, 'Reload Window');
        if (reload === 'Reload Window') {
            await vscode.commands.executeCommand('workbench.action.reloadWindow');
        }
    } catch (err) {
        if (file) {
            fs.rmSync(path.dirname(file), { recursive: true, force: true });
        }
        void vscode.window.showErrorMessage(`The GitStrip extension could not be updated: ${(err as Error).message}`);
    }
}
