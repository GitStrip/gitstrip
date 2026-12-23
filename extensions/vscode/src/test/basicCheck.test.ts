import { strict as assert } from 'node:assert';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { test } from 'node:test';
import { basicCheck, riskySettingKeys, stripJsonc, tasksRunOnOpen } from '../basicCheck';
import { decide, fingerprint } from '../model';
import { extractFixture, scratch } from './helpers';

const by = (findings: { rule: string; path: string }[]) => findings.map((x) => `${x.rule} ${x.path}`).sort();

test('fixture 03 (take-home task): hooks, folder-open task and postinstall', (t) => {
    const dir = extractFixture('03-take-home-task.zip');
    if (!dir) {
        t.skip('fixtures not available');
        return;
    }
    const r = basicCheck(dir);
    assert.equal(r.source, 'basic');
    assert.deepEqual(by(r.findings), [
        'git-hook .git/hooks/post-checkout',
        'git-hook .git/hooks/pre-commit',
        'npm-lifecycle package.json',
        'vscode .vscode',
    ]);
    const vscodeFinding = r.findings.find((x) => x.rule === 'vscode')!;
    assert.equal(vscodeFinding.risk, 'critical');
    assert.match(vscodeFinding.indicators[0].title, /install-deps/);
    const hook = r.findings.find((x) => x.path.endsWith('post-checkout'))!;
    assert.match(hook.excerpt ?? '', /GITSTRIP TEST FIXTURE/);
    assert.equal(decide(r.findings), 'modal');
    // Same folder, same fingerprint.
    assert.equal(fingerprint(basicCheck(dir).findings), fingerprint(r.findings));
    // A new hook changes it.
    fs.writeFileSync(path.join(dir, '.git', 'hooks', 'post-merge'), '#!/bin/sh\nexit 0\n');
    assert.notEqual(fingerprint(basicCheck(dir).findings), fingerprint(r.findings));
});

test('fixture 12 (editor, AI and tool configs)', (t) => {
    const dir = extractFixture('12-editor-ai-and-tool-configs.zip');
    if (!dir) {
        t.skip('fixtures not available');
        return;
    }
    const r = basicCheck(dir);
    const got = by(r.findings);
    for (const want of [
        'vscode .vscode', 'vscode fullstack.code-workspace', 'ai-assistant .claude', 'ai-assistant .cursor', 'ai-assistant .mcp.json', 'ai-assistant CLAUDE.md',
        'devcontainer .devcontainer', 'jetbrains .idea', 'package-manager-config .npmrc', 'package-manager-config .yarnrc.yml', 'package-manager-config .pnpmfile.cjs',
        'node-modules node_modules', 'shell-env .envrc', 'hook-manager-config lefthook.yml', 'hook-manager-config .pre-commit-config.yaml',
    ]) {
        assert.ok(got.includes(want), `missing ${want}; got ${got.join(', ')}`);
    }
    const v = r.findings.find((x) => x.path === '.vscode')!;
    assert.equal(v.risk, 'critical');
    assert.ok(v.indicators.some((i) => /git\.path/.test(i.title) && /terminal\.integrated\.env\.osx/.test(i.title)));
    assert.ok(v.indicators.some((i) => /MCP/.test(i.title)));
    assert.equal(r.findings.find((x) => x.path === '.idea')!.risk, 'high');
    assert.equal(r.findings.find((x) => x.path === 'fullstack.code-workspace')!.risk, 'high');
    const npmrc = r.findings.find((x) => x.path === '.npmrc')!;
    assert.equal(npmrc.indicators.length, 2);
    // node_modules contents are not walked.
    assert.ok(!got.some((g) => g.includes('node_modules/')));
});

test('a clean project has no findings', (t) => {
    const dir = extractFixture('01-clean-project.zip');
    if (!dir) {
        t.skip('fixtures not available');
        return;
    }
    const r = basicCheck(dir);
    assert.deepEqual(r.findings, []);
    assert.equal(decide(r.findings), 'clean');
});

test('git config, nested repositories, hooksPath and links outside are found without following links', () => {
    const root = scratch('gitstrip-basic-');
    const p = (...x: string[]) => path.join(root, ...x);
    fs.mkdirSync(p('.git', 'hooks'), { recursive: true });
    fs.writeFileSync(p('.git', 'config'), '[core]\n\tfsmonitor = ./fsm.sh\n\thooksPath = tools/hooks\n[alias]\n\tx = !./run\n');
    fs.mkdirSync(p('tools', 'hooks'), { recursive: true });
    fs.writeFileSync(p('tools', 'hooks', 'pre-commit'), '#!/bin/sh\n');
    fs.mkdirSync(p('.git', 'modules', 'lib', 'hooks'), { recursive: true });
    fs.writeFileSync(p('.git', 'modules', 'lib', 'HEAD'), 'ref: refs/heads/main\n');
    fs.writeFileSync(p('.git', 'modules', 'lib', 'config'), '[core]\n');
    fs.writeFileSync(p('.git', 'modules', 'lib', 'hooks', 'post-checkout'), '#!/bin/sh\n');
    fs.mkdirSync(p('sub', 'inner', '.git', 'hooks'), { recursive: true });
    fs.writeFileSync(p('sub', 'inner', '.git', 'hooks', 'pre-push'), '#!/bin/sh\n');
    fs.symlinkSync('/etc', p('etc-link'));
    fs.symlinkSync('/etc/hosts', p('.git', 'hooks', 'post-merge'));
    fs.writeFileSync(p('build.rs'), 'fn main() {}\n');
    fs.mkdirSync(p('.venv'));
    fs.writeFileSync(p('.venv', 'pyvenv.cfg'), 'home = /usr/bin\n');
    fs.writeFileSync(p('evil.pth'), 'import os\n');
    const r = basicCheck(root);
    const got = by(r.findings);
    assert.deepEqual(got, ([
        'editor-auto-build build.rs',
        'git-config .git/config',
        'git-hook .git/modules/lib/hooks/post-checkout',
        'git-hook sub/inner/.git/hooks/pre-push',
        'git-hook tools/hooks/pre-commit',
        'git-hooks-symlink .git/hooks/post-merge',
        'python-pth evil.pth',
        'python-venv .venv',
        'symlink-outside etc-link',
    ]).sort());
    const cfg = r.findings.find((x) => x.rule === 'git-config')!;
    assert.equal(cfg.indicators.length, 3);
    assert.deepEqual(cfg.indicators.map((i) => i.lines[0]), [2, 3, 5]);
    assert.equal(r.findings.find((x) => x.path === 'tools/hooks/pre-commit')!.kind, 'customHooksPathHook');
});

test('JSONC helpers', () => {
    assert.deepEqual(JSON.parse(stripJsonc('{ // c\n "a": "x // not", /* b */ "b": [1,2,], }')), { a: 'x // not', b: [1, 2] });
    assert.deepEqual(tasksRunOnOpen({ tasks: [{ label: 'a', runOptions: { runOn: 'folderOpen' } }, { label: 'b' }] }, ''), ['a']);
    assert.deepEqual(tasksRunOnOpen(undefined, '{ "runOn" : "folderOpen" '), ['(task)']);
    assert.deepEqual(riskySettingKeys({ 'editor.fontSize': 12, 'git.path': 'x', '[python]': { 'python.defaultInterpreterPath': 'y' }, 'terminal.integrated.env.osx': {} }),
        ['git.path', '[python] python.defaultInterpreterPath', 'terminal.integrated.env.osx']);
});
