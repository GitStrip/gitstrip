import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { compareSemver, DOWNLOAD_HOSTS, isAllowedUrl, MANIFEST_HOSTS, MANIFEST_URL, parseManifest } from '../updates';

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

const HEX = 'ab'.repeat(32);
const URL_OK = 'https://github.com/GitStrip/gitstrip/releases/download/v2.4.0/gitstrip-vscode-2.4.0.vsix';

test('parseManifest accepts a good manifest and ignores extra fields', () => {
    assert.deepEqual(parseManifest({ version: '2.4.0', url: URL_OK, sha256: HEX }),
        { version: '2.4.0', url: URL_OK, sha256: HEX, name: 'gitstrip-vscode-2.4.0.vsix' });
    const m = parseManifest({ version: '2.4.0-beta.1', url: URL_OK, sha256: HEX.toUpperCase(), notes: 'x', minVSCode: '1.90.0' });
    assert.equal(m?.sha256, HEX);
    assert.equal(m?.version, '2.4.0-beta.1');
    assert.equal(parseManifest({ version: '2.4.0', url: 'https://objects.githubusercontent.com/a/gitstrip-vscode-2.4.0.vsix', sha256: HEX })?.name, 'gitstrip-vscode-2.4.0.vsix');
});

test('parseManifest rejects bad hosts, http, bad hashes and bad versions', () => {
    const ok = { version: '2.4.0', url: URL_OK, sha256: HEX };
    assert.equal(parseManifest({ ...ok, url: 'https://evil.invalid/gitstrip-vscode-2.4.0.vsix' }), undefined);
    assert.equal(parseManifest({ ...ok, url: 'https://gitstrip.github.io/gitstrip-vscode-2.4.0.vsix' }), undefined);
    assert.equal(parseManifest({ ...ok, url: 'https://github.com.evil.invalid/x.vsix' }), undefined);
    assert.equal(parseManifest({ ...ok, url: URL_OK.replace('https:', 'http:') }), undefined);
    assert.equal(parseManifest({ ...ok, url: URL_OK.replace('.vsix', '.zip') }), undefined);
    assert.equal(parseManifest({ ...ok, sha256: HEX.slice(1) }), undefined);
    assert.equal(parseManifest({ ...ok, sha256: 'z'.repeat(64) }), undefined);
    assert.equal(parseManifest({ ...ok, sha256: undefined }), undefined);
    assert.equal(parseManifest({ ...ok, version: 'two' }), undefined);
    assert.equal(parseManifest({ ...ok, version: 'v2.4.0' }), undefined);
    assert.equal(parseManifest({ ...ok, version: 240 }), undefined);
    assert.equal(parseManifest(null), undefined);
    assert.equal(parseManifest([ok]), undefined);
});

test('isAllowedUrl allows HTTPS on the given hosts only', () => {
    assert.equal(isAllowedUrl(MANIFEST_URL, MANIFEST_HOSTS), true);
    assert.equal(isAllowedUrl(MANIFEST_URL, DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('https://github.com/a', DOWNLOAD_HOSTS), true);
    assert.equal(isAllowedUrl('https://objects.githubusercontent.com/a', DOWNLOAD_HOSTS), true);
    assert.equal(isAllowedUrl('https://release-assets.githubusercontent.com/a', DOWNLOAD_HOSTS), true);
    assert.equal(isAllowedUrl('https://api.github.com/repos', DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('http://github.com/a', DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('http://gitstrip.github.io/vscode/latest.json', MANIFEST_HOSTS), false);
    assert.equal(isAllowedUrl('https://user@github.com/a', DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('https://github.com:8443/a', DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('file:///etc/passwd', DOWNLOAD_HOSTS), false);
    assert.equal(isAllowedUrl('nonsense', DOWNLOAD_HOSTS), false);
});
