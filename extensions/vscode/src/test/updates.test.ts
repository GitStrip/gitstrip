import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { compareSemver, findVsixAsset, isAllowedUrl, parseSha256File } from '../updates';

test('compareSemver', () => {
    assert.equal(compareSemver('2.3.0', '2.3.0'), 0);
    assert.equal(compareSemver('v2.3.1', '2.3.0'), 1);
    assert.equal(compareSemver('2.10.0', '2.9.9'), 1);
    assert.equal(compareSemver('2.3.0', '3.0.0'), -1);
    assert.equal(compareSemver('2.4.0-beta.1', '2.4.0'), -1);
    assert.equal(compareSemver('2.4.0-beta.2', '2.4.0-beta.10'), -1);
    assert.equal(compareSemver('2.4.0-alpha', '2.4.0-beta'), -1);
    assert.equal(compareSemver('2.4.0-1', '2.4.0-alpha'), -1);
    assert.equal(compareSemver('2.4.0+build', '2.4.0'), 0);
    assert.throws(() => compareSemver('two', '2.0.0'));
});

test('parseSha256File', () => {
    const hex = 'a'.repeat(64);
    assert.equal(parseSha256File(`${hex}  gitstrip-vscode-2.4.0.vsix\n`, 'gitstrip-vscode-2.4.0.vsix'), hex);
    assert.equal(parseSha256File(`${hex.toUpperCase()} *gitstrip-vscode-2.4.0.vsix`, 'gitstrip-vscode-2.4.0.vsix'), hex);
    assert.equal(parseSha256File(`${hex}\n`, 'gitstrip-vscode-2.4.0.vsix'), hex);
    assert.equal(parseSha256File(`${hex}  other.vsix\n`, 'gitstrip-vscode-2.4.0.vsix'), undefined);
    assert.equal(parseSha256File('not a hash  gitstrip-vscode-2.4.0.vsix', 'gitstrip-vscode-2.4.0.vsix'), undefined);
    assert.equal(parseSha256File(`${'b'.repeat(64)}  other.vsix\n${hex}  dist/gitstrip-vscode-2.4.0.vsix`, 'gitstrip-vscode-2.4.0.vsix'), hex);
    assert.equal(parseSha256File('', 'x'), undefined);
});

test('findVsixAsset picks the vsix with a checksum from GitHub hosts only', () => {
    const dl = (n: string) => `https://github.com/GitStrip/gitstrip/releases/download/v2.4.0/${n}`;
    const release = {
        html_url: 'https://github.com/GitStrip/gitstrip/releases/tag/v2.4.0',
        assets: [
            { name: 'GitStrip-2.4.0.zip', browser_download_url: dl('GitStrip-2.4.0.zip') },
            { name: 'gitstrip-vscode-2.4.0.vsix', browser_download_url: dl('gitstrip-vscode-2.4.0.vsix') },
            { name: 'gitstrip-vscode-2.4.0.vsix.sha256', browser_download_url: dl('gitstrip-vscode-2.4.0.vsix.sha256') },
            { name: 'gitstrip-vscode-2.5.0.vsix', browser_download_url: dl('gitstrip-vscode-2.5.0.vsix') },
        ],
    };
    const a = findVsixAsset(release)!;
    assert.equal(a.version, '2.4.0'); // 2.5.0 has no checksum
    assert.equal(a.shaUrl, dl('gitstrip-vscode-2.4.0.vsix.sha256'));
    assert.equal(findVsixAsset({ ...release, prerelease: true }), undefined);
    assert.equal(findVsixAsset({ assets: [
        { name: 'gitstrip-vscode-2.4.0.vsix', browser_download_url: 'https://evil.invalid/x.vsix' },
        { name: 'gitstrip-vscode-2.4.0.vsix.sha256', browser_download_url: dl('x') },
    ] }), undefined);
    assert.equal(findVsixAsset(null), undefined);
});

test('isAllowedUrl allows HTTPS GitHub hosts only', () => {
    assert.equal(isAllowedUrl('https://github.com/a'), true);
    assert.equal(isAllowedUrl('https://objects.githubusercontent.com/a'), true);
    assert.equal(isAllowedUrl('https://release-assets.githubusercontent.com/a'), true);
    assert.equal(isAllowedUrl('https://api.github.com/repos'), true);
    assert.equal(isAllowedUrl('http://github.com/a'), false);
    assert.equal(isAllowedUrl('https://github.com.evil.invalid/a'), false);
    assert.equal(isAllowedUrl('https://user@github.com/a'), false);
    assert.equal(isAllowedUrl('https://github.com:8443/a'), false);
    assert.equal(isAllowedUrl('file:///etc/passwd'), false);
    assert.equal(isAllowedUrl('nonsense'), false);
});
