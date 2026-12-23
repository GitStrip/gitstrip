import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { detailsHtml, escapeHtml, showInvisible } from '../details';

test('details page escapes everything from the project and allows no scripts', () => {
    const evil = '<script>alert(1)</script><img src=x onerror=alert(2)>"\'`';
    const html = detailsHtml({
        source: 'gitstrip', toolVersion: '2.3.0', target: '/t', scannedFiles: 1,
        findings: [{ rule: evil, title: evil, kind: 'gitHook', risk: 'critical', action: 'remove', path: evil, container: '', name: evil, trigger: evil, summary: evil,
            indicators: [{ rule: evil, title: evil, risk: 'high', lines: [1] }], excerpt: `${evil}\u202Egnp.exe` }],
    }, `/x/${evil}`, 'vscode-resource:');
    assert.ok(!html.includes('<script'));
    assert.ok(!html.includes('<img'));
    assert.match(html, /script-src 'none'/);
    assert.match(html, /default-src 'none'/);
    assert.match(html, /⟦U\+202E⟧/);
    assert.match(html, /Do not trust this folder/);
    assert.equal(escapeHtml('<a href="x">&</a>'), '&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;');
    assert.equal(showInvisible('a\u200Bb'), 'a⟦U+200B⟧b');

    const nm = detailsHtml({ source: 'basic', toolVersion: 'basic', target: '/t', scannedFiles: 1,
        findings: [{ rule: 'devcontainer', title: 'Dev container', kind: 'toolConfig', risk: 'high', action: 'remove', path: '.devcontainer', container: '', name: '', trigger: '', summary: '', indicators: [] }] }, '/t', 'x');
    assert.match(nm, /Reopen in Container/);
    assert.ok(!nm.includes('Can run by itself'));
});
