import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { parseGitConfig, riskySettings } from '../gitconfig';

test('parses sections, subsections, quoting, escapes and continuation lines like git', () => {
    const text = '\uFEFF[core]\n\trepositoryformatversion = 0\n\tbare\n[remote "origin"]\n\turl = "https://example.invalid/a b.git" ; comment\n'
        + '[alias.Sub] co = !sh -c \\\n  "echo hi"\n[core] fsmonitor = "./x # not a comment"\n# [core] pager = less\n';
    const e = parseGitConfig(text);
    const get = (name: string) => e.find((x) => (x.subsection ? `${x.section}.${x.subsection}.${x.key}` : `${x.section}.${x.key}`) === name);
    assert.equal(get('core.repositoryformatversion')?.value, '0');
    assert.equal(get('core.bare')?.value, 'true');
    assert.equal(get('remote.origin.url')?.value, 'https://example.invalid/a b.git');
    assert.equal(get('alias.sub.co')?.value, '!sh -c   echo hi');
    assert.equal(get('alias.sub.co')?.line, 6);
    assert.equal(get('core.fsmonitor')?.value, './x # not a comment');
    assert.equal(get('core.fsmonitor')?.line, 8);
    assert.equal(get('core.pager'), undefined);
});

test('finds every setting that runs a command', () => {
    const text = [
        '[core]', 'hooksPath = .githooks', 'fsmonitor = ./fsm.sh', 'sshCommand = ./ssh', 'pager = ./p', 'editor = ./e',
        '[sequence]', 'editor = ./s', '[alias]', 'st = status', 'x = !./run.sh',
        '[filter "lfs"]', 'smudge = ./sm', 'clean = ./c', 'process = ./pr', '[diff "bin"]', 'textconv = ./t', 'command = ./d',
        '[merge "m"]', 'driver = ./m', '[credential]', 'helper = ./h', '[include]', 'path = ../evil.cfg',
        '[includeIf "gitdir:/"]', 'path = ../evil2.cfg', '[uploadpack]', 'packObjectsHook = ./u', '[core]', 'fsmonitor = false',
    ].join('\n');
    const names = riskySettings(parseGitConfig(text)).map((r) => r.name);
    assert.deepEqual(names, [
        'core.hookspath', 'core.fsmonitor', 'core.sshcommand', 'core.pager', 'core.editor', 'sequence.editor', 'alias.x',
        'filter.lfs.smudge', 'filter.lfs.clean', 'filter.lfs.process', 'diff.bin.textconv', 'diff.bin.command', 'merge.m.driver',
        'credential.helper', 'include.path', 'includeif.gitdir:/.path', 'uploadpack.packobjectshook',
    ]);
});

test('an ordinary config is clean', () => {
    const text = '[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = false\n[remote "origin"]\n\turl = git@github.com:a/b.git\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n[branch "main"]\n\tremote = origin\n';
    assert.deepEqual(riskySettings(parseGitConfig(text)), []);
});
