// Update check against GitHub Releases (not the Marketplace). Uses Node's https module only.
// Nothing here imports `vscode`.

import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as https from 'node:https';
import * as os from 'node:os';
import * as path from 'node:path';

export const RELEASES_API = 'https://api.github.com/repos/GitStrip/gitstrip/releases/latest';
export const USER_AGENT = 'GitStrip-VSCode';
/** Hosts a download may come from or be redirected to. GitHub serves release files from the last two. */
export const ALLOWED_HOSTS = new Set(['api.github.com', 'github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com']);

const SEMVER = /^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/;

/** -1, 0 or 1. Throws on something that is not a version. Pre-releases sort before the release. */
export function compareSemver(a: string, b: string): number {
    const pa = SEMVER.exec(a.trim());
    const pb = SEMVER.exec(b.trim());
    if (!pa || !pb) {
        throw new Error(`not a version: ${!pa ? a : b}`);
    }
    for (let i = 1; i <= 3; i++) {
        const d = Number(pa[i]) - Number(pb[i]);
        if (d !== 0) {
            return d > 0 ? 1 : -1;
        }
    }
    const ra = pa[4];
    const rb = pb[4];
    if (ra === rb) {
        return 0;
    }
    if (ra === undefined) {
        return 1;
    }
    if (rb === undefined) {
        return -1;
    }
    const xa = ra.split('.');
    const xb = rb.split('.');
    for (let i = 0; i < Math.max(xa.length, xb.length); i++) {
        if (xa[i] === undefined) {
            return -1;
        }
        if (xb[i] === undefined) {
            return 1;
        }
        const na = /^\d+$/.test(xa[i]);
        const nb = /^\d+$/.test(xb[i]);
        if (na && nb) {
            const d = Number(xa[i]) - Number(xb[i]);
            if (d !== 0) {
                return d > 0 ? 1 : -1;
            }
        } else if (na !== nb) {
            return na ? -1 : 1;
        } else if (xa[i] !== xb[i]) {
            return xa[i] < xb[i] ? -1 : 1;
        }
    }
    return 0;
}

/** Reads a `.sha256` file (`<hex>  <filename>`, `<hex> *<filename>` or just `<hex>`). */
export function parseSha256File(text: string, expectedName: string): string | undefined {
    for (const raw of text.split(/\r?\n/)) {
        const line = raw.trim();
        if (line === '') {
            continue;
        }
        const m = /^([0-9a-fA-F]{64})(?:\s+\*?(.+))?$/.exec(line);
        if (!m) {
            return undefined;
        }
        if (m[2] !== undefined && path.basename(m[2].trim()) !== expectedName) {
            continue;
        }
        return m[1].toLowerCase();
    }
    return undefined;
}

export interface UpdateAsset {
    version: string;
    name: string;
    vsixUrl: string;
    shaUrl: string;
    releaseUrl: string;
}

/** Finds `gitstrip-vscode-<version>.vsix` and its `.sha256` in a GitHub release. */
export function findVsixAsset(release: unknown): UpdateAsset | undefined {
    if (!release || typeof release !== 'object') {
        return undefined;
    }
    const r = release as { assets?: unknown; html_url?: unknown; draft?: unknown; prerelease?: unknown };
    if (r.draft === true || r.prerelease === true || !Array.isArray(r.assets)) {
        return undefined;
    }
    const assets = r.assets.flatMap((a): Array<{ name: string; url: string }> => {
        const x = a as { name?: unknown; browser_download_url?: unknown } | null;
        return typeof x?.name === 'string' && typeof x.browser_download_url === 'string' ? [{ name: x.name, url: x.browser_download_url }] : [];
    });
    let best: UpdateAsset | undefined;
    for (const a of assets) {
        const m = /^gitstrip-vscode-(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\.vsix$/.exec(a.name);
        if (!m) {
            continue;
        }
        const sha = assets.find((s) => s.name === `${a.name}.sha256`);
        if (!sha || !isAllowedUrl(a.url) || !isAllowedUrl(sha.url)) {
            continue;
        }
        if (!best || compareSemver(m[1], best.version) > 0) {
            best = { version: m[1], name: a.name, vsixUrl: a.url, shaUrl: sha.url, releaseUrl: typeof r.html_url === 'string' ? r.html_url : 'https://github.com/GitStrip/gitstrip/releases/latest' };
        }
    }
    return best;
}

export function isAllowedUrl(url: string): boolean {
    try {
        const u = new URL(url);
        return u.protocol === 'https:' && ALLOWED_HOSTS.has(u.hostname.toLowerCase()) && u.port === '' && u.username === '' && u.password === '';
    } catch {
        return false;
    }
}

/** GET over HTTPS, following up to 5 redirects, each to an allowed host only. */
export function httpsGet(url: string, maxBytes: number, accept = 'application/octet-stream', redirects = 5): Promise<Buffer> {
    return new Promise((resolve, reject) => {
        if (!isAllowedUrl(url)) {
            reject(new Error(`refusing to download from ${url}`));
            return;
        }
        const req = https.get(url, { headers: { 'User-Agent': USER_AGENT, Accept: accept }, timeout: 30000 }, (res) => {
            const status = res.statusCode ?? 0;
            if (status >= 300 && status < 400 && res.headers.location) {
                res.resume();
                if (redirects <= 0) {
                    reject(new Error('too many redirects'));
                    return;
                }
                const next = new URL(res.headers.location, url).toString();
                httpsGet(next, maxBytes, accept, redirects - 1).then(resolve, reject);
                return;
            }
            if (status !== 200) {
                res.resume();
                reject(new Error(`HTTP ${status} from ${new URL(url).hostname}`));
                return;
            }
            const chunks: Buffer[] = [];
            let size = 0;
            res.on('data', (c: Buffer) => {
                size += c.length;
                if (size > maxBytes) {
                    req.destroy(new Error('download too large'));
                    return;
                }
                chunks.push(c);
            });
            res.on('end', () => resolve(Buffer.concat(chunks)));
            res.on('error', reject);
        });
        req.on('timeout', () => req.destroy(new Error('the request timed out')));
        req.on('error', reject);
    });
}

export async function fetchLatestAsset(): Promise<UpdateAsset | undefined> {
    const body = await httpsGet(RELEASES_API, 2 * 1024 * 1024, 'application/vnd.github+json');
    return findVsixAsset(JSON.parse(body.toString('utf8')));
}

export function sha256Hex(data: Buffer): string {
    return createHash('sha256').update(data).digest('hex');
}

/** Downloads the vsix and its checksum into a new private temporary folder and checks the hash. */
export async function downloadVerified(asset: UpdateAsset): Promise<string> {
    const shaText = (await httpsGet(asset.shaUrl, 64 * 1024, 'application/octet-stream')).toString('utf8');
    const expected = parseSha256File(shaText, asset.name);
    if (!expected) {
        throw new Error('the checksum file could not be read');
    }
    const vsix = await httpsGet(asset.vsixUrl, 50 * 1024 * 1024, 'application/octet-stream');
    const actual = sha256Hex(vsix);
    if (actual !== expected) {
        throw new Error('the download does not match its checksum');
    }
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gitstrip-vscode-'));
    const file = path.join(dir, asset.name);
    fs.writeFileSync(file, vsix, { mode: 0o600, flag: 'wx' });
    return file;
}
