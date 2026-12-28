import { execFileSync } from 'node:child_process';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

export const FIXTURES = path.resolve(__dirname, '..', '..', '..', '..', 'TestFixtures');

const made: string[] = [];
// Each test file runs in its own process; its scratch folders go when it ends.
process.on('exit', () => {
    for (const dir of made) {
        try {
            fs.rmSync(dir, { recursive: true, force: true });
        } catch {
            // Best effort: a folder still in use is left for the system to clear.
        }
    }
});

/** A fresh scratch folder, deleted when the tests end. GITSTRIP_SCRATCH chooses where (defaults to the system temporary folder). */
export function scratch(prefix: string): string {
    const base = process.env.GITSTRIP_SCRATCH ?? os.tmpdir();
    fs.mkdirSync(base, { recursive: true });
    const dir = fs.mkdtempSync(path.join(base, prefix));
    made.push(dir);
    return dir;
}

/** Extracts a fixture zip with unzip (nothing in it is run) and returns its single top folder. */
export function extractFixture(zipName: string): string | undefined {
    const zip = path.join(FIXTURES, zipName);
    if (!fs.existsSync(zip)) {
        return undefined;
    }
    const dir = scratch('gitstrip-fx-');
    execFileSync('/usr/bin/unzip', ['-q', zip, '-d', dir]);
    const entries = fs.readdirSync(dir).filter((n) => n !== '__MACOSX');
    return entries.length === 1 ? path.join(dir, entries[0]) : dir;
}
