// Update check against a small manifest on gitstrip.github.io (not the Marketplace); the vsix
// itself comes from GitHub Releases. Uses Node's https module only.
// Nothing here imports `vscode`.

import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import * as https from 'node:https';
import * as os from 'node:os';
import * as path from 'node:path';

export const MANIFEST_URL = 'https://gitstrip.github.io/vscode/latest.json';
export const USER_AGENT = 'GitStrip-VSCode';
/** The only host the update manifest is read from. */
export const MANIFEST_HOSTS: ReadonlySet<string> = new Set(['gitstrip.github.io']);
/** Hosts the vsix may come from or be redirected to. GitHub serves release files from the last two. */
export const DOWNLOAD_HOSTS: ReadonlySet<string> = new Set(['github.com', 'objects.githubusercontent.com', 'release-assets.githubusercontent.com']);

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

export interface UpdateManifest {
    version: string;
    url: string;
    sha256: string;
    /** The vsix file name, taken from the URL. */
    name: string;
}

/**
 * Checks the update manifest ({"version", "url", "sha256"}). Unknown extra fields are ignored.
 * Returns undefined if anything is missing or not as expected.
 */
export function parseManifest(data: unknown): UpdateManifest | undefined {
    if (!data || typeof data !== 'object' || Array.isArray(data)) {
        return undefined;
    }
    const d = data as Record<string, unknown>;
    const { version, url, sha256 } = d;
    if (typeof version !== 'string' || !SEMVER.test(version) || version.startsWith('v')) {
        return undefined;
    }
    if (typeof url !== 'string' || !isAllowedUrl(url, DOWNLOAD_HOSTS)) {
        return undefined;
    }
    const name = decodeURIComponent(new URL(url).pathname.split('/').pop() ?? '');
    if (!/^[A-Za-z0-9._-]+\.vsix$/.test(name)) {
        return undefined;
    }
    if (typeof sha256 !== 'string' || !/^[0-9a-fA-F]{64}$/.test(sha256)) {
        return undefined;
    }
    return { version, url, sha256: sha256.toLowerCase(), name };
}

export function isAllowedUrl(url: string, hosts: ReadonlySet<string>): boolean {
    try {
        const u = new URL(url);
        return u.protocol === 'https:' && hosts.has(u.hostname.toLowerCase()) && u.port === '' && u.username === '' && u.password === '';
    } catch {
        return false;
    }
}

/** GET over HTTPS, following up to 5 redirects, each to an allowed host only. */
export function httpsGet(url: string, hosts: ReadonlySet<string>, maxBytes: number, accept = 'application/octet-stream', redirects = 5): Promise<Buffer> {
    return new Promise((resolve, reject) => {
        if (!isAllowedUrl(url, hosts)) {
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
                httpsGet(next, hosts, maxBytes, accept, redirects - 1).then(resolve, reject);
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

/** Reads the update manifest from gitstrip.github.io. Undefined if it is not valid. */
export async function fetchManifest(): Promise<UpdateManifest | undefined> {
    const body = await httpsGet(MANIFEST_URL, MANIFEST_HOSTS, 64 * 1024, 'application/json');
    return parseManifest(JSON.parse(body.toString('utf8')));
}

export function sha256Hex(data: Buffer): string {
    return createHash('sha256').update(data).digest('hex');
}

/** Downloads the vsix into a new private temporary folder and checks it against the manifest's hash. */
export async function downloadVerified(manifest: UpdateManifest): Promise<string> {
    const vsix = await httpsGet(manifest.url, DOWNLOAD_HOSTS, 50 * 1024 * 1024, 'application/octet-stream');
    if (sha256Hex(vsix) !== manifest.sha256) {
        throw new Error('the download does not match its checksum');
    }
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gitstrip-vscode-'));
    const file = path.join(dir, manifest.name);
    fs.writeFileSync(file, vsix, { mode: 0o600, flag: 'wx' });
    return file;
}
