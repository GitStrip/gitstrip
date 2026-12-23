// Finds and runs `gitstrip-scan`. Uses execFile (never a shell) and kills the scanner on timeout.

import { execFile } from 'node:child_process';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { parseReport, ScanResult } from './model';

export const APP_PATH = '/Applications/GitStrip.app';
export const APP_SCANNER = `${APP_PATH}/Contents/MacOS/gitstrip-scan`;

function isExecutableFile(p: string): boolean {
    try {
        const st = fs.statSync(p);
        if (!st.isFile()) {
            return false;
        }
        fs.accessSync(p, fs.constants.X_OK);
        return true;
    } catch {
        return false;
    }
}

function inside(child: string, parent: string): boolean {
    const rel = path.relative(parent, child);
    return rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel));
}

/**
 * Where gitstrip-scan is. `configured` comes from the user's own settings. PATH entries that are
 * relative, or inside any of `avoid` (the folders being checked), are skipped so a project cannot
 * put its own "gitstrip-scan" first.
 */
export function findScanner(configured: string, envPath: string | undefined, avoid: string[] = [], appScanner = APP_SCANNER): string | undefined {
    const c = configured.trim();
    if (c !== '') {
        return path.isAbsolute(c) && isExecutableFile(c) && !avoid.some((a) => inside(path.resolve(c), a)) ? c : undefined;
    }
    for (const dir of (envPath ?? '').split(path.delimiter)) {
        if (dir === '' || !path.isAbsolute(dir) || avoid.some((a) => inside(path.resolve(dir), a))) {
            continue;
        }
        const candidate = path.join(dir, process.platform === 'win32' ? 'gitstrip-scan.exe' : 'gitstrip-scan');
        if (isExecutableFile(candidate)) {
            return candidate;
        }
    }
    return isExecutableFile(appScanner) ? appScanner : undefined;
}

export class ScanError extends Error {
    constructor(message: string, readonly timedOut = false) {
        super(message);
    }
}

export interface RunHandle {
    promise: Promise<ScanResult>;
    cancel(): void;
}

/** Runs `gitstrip-scan <folder> --json --no-record`. Exit 0 and 1 are results; anything else is an error. */
export function runScanner(scanner: string, folder: string, timeoutMs: number): RunHandle {
    let child: ReturnType<typeof execFile> | undefined;
    const promise = new Promise<ScanResult>((resolve, reject) => {
        child = execFile(scanner, [path.resolve(folder), '--json', '--no-record'], {
            timeout: timeoutMs,
            killSignal: 'SIGKILL',
            maxBuffer: 128 * 1024 * 1024,
            windowsHide: true,
            encoding: 'utf8',
            cwd: path.dirname(scanner),
        }, (error, stdout, stderr) => {
            if (error) {
                const e = error as Error & { killed?: boolean; code?: number | string | null; signal?: string | null };
                if (e.killed || e.signal === 'SIGKILL') {
                    reject(new ScanError(`gitstrip-scan took longer than ${Math.round(timeoutMs / 1000)} seconds`, true));
                    return;
                }
                if (e.code !== 1) {
                    const last = String(stderr).trim().split('\n').pop() ?? '';
                    reject(new ScanError(`gitstrip-scan failed (${e.code ?? e.signal ?? 'error'})${last ? ': ' + last.slice(0, 300) : ''}`));
                    return;
                }
            }
            try {
                resolve(parseReport(String(stdout)));
            } catch (err) {
                reject(new ScanError(`could not read gitstrip-scan's report: ${(err as Error).message}`));
            }
        });
    });
    return {
        promise,
        cancel: () => {
            child?.kill('SIGKILL');
        },
    };
}
