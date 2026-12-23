import { strict as assert } from 'node:assert';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { test } from 'node:test';
import { findScanner, runScanner, ScanError } from '../scanner';
import { scratch } from './helpers';

function fakeScanner(dir: string, body: string): string {
    const p = path.join(dir, 'gitstrip-scan');
    fs.writeFileSync(p, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
    return p;
}

test('findScanner prefers the configured path, then PATH, skipping relative and project folders', () => {
    const bin = scratch('gitstrip-bin-');
    const project = scratch('gitstrip-project-');
    const s = fakeScanner(bin, 'exit 0');
    const planted = fakeScanner(project, 'exit 0');
    assert.equal(findScanner(s, '', [], '/nonexistent'), s);
    assert.equal(findScanner('relative/gitstrip-scan', bin, [], '/nonexistent'), undefined);
    assert.equal(findScanner('', `${project}${path.delimiter}${bin}`, [project], '/nonexistent'), s);
    assert.equal(findScanner('', `.${path.delimiter}${bin}`, [], '/nonexistent'), s);
    assert.equal(findScanner(planted, '', [project], '/nonexistent'), undefined);
    assert.equal(findScanner('', '', [], s), s);
    assert.equal(findScanner('', '', [], '/nonexistent'), undefined);
});

test('runScanner treats exit 0 and 1 as results and 2 as an error', async () => {
    const dir = scratch('gitstrip-run-');
    const one = fakeScanner(dir, `echo progress >&2\n[ "$2 $3" = "--json --no-record" ] || exit 2\nprintf '{"version":"9.9.9","findings":[{"rule":"git-hook","risk":"critical","action":"remove","path":"%s/x"}]}\\n' "$1"\nexit 1`);
    const r = await runScanner(one, dir, 10000).promise;
    assert.equal(r.toolVersion, '9.9.9');
    assert.equal(r.findings[0].path, `${path.resolve(dir)}/x`);
    const dir2 = scratch('gitstrip-run-');
    const two = fakeScanner(dir2, 'echo "bad folder" >&2\nexit 2');
    await assert.rejects(runScanner(two, dir2, 10000).promise, (e: unknown) => e instanceof ScanError && /bad folder/.test(e.message) && !e.timedOut);
    const dir3 = scratch('gitstrip-run-');
    const junk = fakeScanner(dir3, 'echo not json');
    await assert.rejects(runScanner(junk, dir3, 10000).promise, ScanError);
});

test('runScanner kills the scanner on timeout', async () => {
    const dir = scratch('gitstrip-run-');
    const slow = fakeScanner(dir, 'exec sleep 30');
    const started = Date.now();
    await assert.rejects(runScanner(slow, dir, 500).promise, (e: unknown) => e instanceof ScanError && e.timedOut);
    assert.ok(Date.now() - started < 5000);
});
