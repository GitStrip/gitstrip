import { strict as assert } from 'node:assert';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { test } from 'node:test';
import { decide, Finding, fingerprint, isUrgent, modalSummary, parseReport, resolveFindingFile } from '../model';
import { scratch } from './helpers';

function f(over: Partial<Finding>): Finding {
    return { rule: 'git-hook', title: 'Hook', kind: 'gitHook', risk: 'critical', action: 'remove', path: '.git/hooks/pre-commit', container: '', name: 'pre-commit', trigger: 'commit', summary: '', indicators: [], ...over };
}

const SAMPLE = JSON.stringify({
    schema: 1, tool: 'gitstrip-scan', version: '2.3.0', target: '/x/task', scannedFiles: 37, repositories: ['.git'], nestedArchives: [], counts: {},
    findings: [
        { rule: 'git-hook', title: 'Hook files in a git folder', kind: 'gitHook', risk: 'critical', action: 'remove', path: '.git/hooks/post-checkout', container: '', name: 'post-checkout', trigger: 'git checkout', summary: 'An active git hook.', indicators: [{ rule: 'network', title: 'Talks to the internet', risk: 'high', lines: [8, 26] }], excerpt: '#!/bin/sh\necho hi' },
        { rule: 'npm-lifecycle', title: 'npm install scripts', kind: 'autoRun', risk: 'HIGH', action: 'warn', path: 'package.json', container: '', name: 'package.json: postinstall', trigger: 'npm install', summary: 's', indicators: [] },
        { rule: 'weird', risk: 'nonsense', action: 'delete', path: 'x', indicators: [{ lines: [1, -2, 'a', 3.5] }] },
        'not an object',
    ],
});

test('parseReport reads the gitstrip-scan JSON into the model', () => {
    const r = parseReport(SAMPLE);
    assert.equal(r.source, 'gitstrip');
    assert.equal(r.toolVersion, '2.3.0');
    assert.equal(r.scannedFiles, 37);
    assert.equal(r.findings.length, 3);
    assert.equal(r.findings[0].indicators[0].lines.length, 2);
    assert.equal(r.findings[0].excerpt, '#!/bin/sh\necho hi');
    assert.equal(r.findings[1].risk, 'high');
    assert.equal(r.findings[1].excerpt, undefined);
    // Unknown values are coerced, never trusted.
    assert.equal(r.findings[2].risk, 'caution');
    assert.equal(r.findings[2].action, 'warn');
    assert.equal(r.findings[2].title, '');
    assert.deepEqual(r.findings[2].indicators[0].lines, [1]);
});

test('parseReport rejects things that are not reports', () => {
    assert.throws(() => parseReport('not json'));
    assert.throws(() => parseReport('{"findings": 3}'));
    assert.throws(() => parseReport('[]'));
    assert.equal(parseReport('{"findings": []}').findings.length, 0);
});

test('modal only for on-disk findings that would be removed or are high/critical', () => {
    assert.equal(isUrgent(f({})), true);
    assert.equal(isUrgent(f({ action: 'warn', risk: 'high' })), true);
    assert.equal(isUrgent(f({ action: 'remove', risk: 'info' })), true);
    assert.equal(isUrgent(f({ action: 'warn', risk: 'caution' })), false);
    assert.equal(isUrgent(f({ container: 'fonts.zip' })), false);
    assert.equal(isUrgent(f({ kind: 'gitHistory' })), false);
    // Need a further step to run: listed, never modal.
    assert.equal(isUrgent(f({ rule: 'node-modules', kind: 'toolConfig', risk: 'caution', path: 'node_modules' })), false);
    assert.equal(isUrgent(f({ rule: 'devcontainer', kind: 'toolConfig', risk: 'high', path: '.devcontainer' })), false);
    assert.equal(decide([f({ rule: 'node-modules', risk: 'caution' }), f({ rule: 'devcontainer', risk: 'high' })]), 'notify');
    assert.equal(decide([]), 'clean');
    assert.equal(decide([f({ container: 'a.zip' }), f({ kind: 'gitHistory' })]), 'notify');
    assert.equal(decide([f({ container: 'a.zip' }), f({})]), 'modal');
    assert.equal(decide([f({ action: 'warn', risk: 'caution' })]), 'notify');
});

test('fingerprint is order-independent and changes when findings change', () => {
    const a = f({});
    const b = f({ rule: 'vscode', path: '.vscode', kind: 'toolConfig' });
    assert.equal(fingerprint([a, b]), fingerprint([b, a]));
    assert.equal(fingerprint([a, b]), fingerprint([b, a, a]));
    assert.notEqual(fingerprint([a]), fingerprint([a, b]));
    assert.notEqual(fingerprint([a]), fingerprint([f({ risk: 'high' })]));
    assert.notEqual(fingerprint([a]), fingerprint([f({ path: '.git/hooks/post-checkout' })]));
    // Text changes that do not change rule, path or risk keep the fingerprint.
    assert.equal(fingerprint([a]), fingerprint([f({ summary: 'other words' })]));
    assert.match(fingerprint([]), /^[0-9a-f]{64}$/);
});

test('modal summary names the top three and tells the user not to trust the folder', () => {
    const findings = [f({}), f({ path: '.git/hooks/post-checkout' }), f({ rule: 'vscode', path: '.vscode' }), f({ rule: 'x', path: 'y' }), f({ container: 'a.zip' })];
    const text = modalSummary({ source: 'basic', toolVersion: 'basic', target: '/t', scannedFiles: 1, findings }, 'task');
    assert.match(text, /contains 4 things/);
    assert.match(text, /…and 1 more/);
    assert.match(text, /Do not trust this folder/);
    assert.match(text, /basic check/);
});

test('resolveFindingFile finds real files, strips the folder-name prefix and never leaves the folder', () => {
    const root = scratch('gitstrip-resolve-');
    const folder = path.join(root, 'task');
    fs.mkdirSync(path.join(folder, '.vscode'), { recursive: true });
    fs.writeFileSync(path.join(folder, 'package.json'), '{}');
    fs.writeFileSync(path.join(folder, '.vscode', 'tasks.json'), '{}');
    fs.writeFileSync(path.join(root, 'outside.json'), '{}');
    const real = fs.realpathSync(folder);
    assert.equal(resolveFindingFile(real, f({ path: 'package.json' })), path.join(real, 'package.json'));
    assert.equal(resolveFindingFile(real, f({ path: 'task/package.json' })), path.join(real, 'package.json'));
    assert.equal(resolveFindingFile(real, f({ path: '.vscode' })), path.join(real, '.vscode', 'tasks.json'));
    assert.equal(resolveFindingFile(real, f({ path: '../outside.json' })), undefined);
    assert.equal(resolveFindingFile(real, f({ path: 'package.json', container: 'a.zip' })), undefined);
    assert.equal(resolveFindingFile(real, f({ path: 'missing.json' })), undefined);
});
