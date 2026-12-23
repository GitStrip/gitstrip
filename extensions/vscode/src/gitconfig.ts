// A small git config parser that follows git's own rules closely enough to see what git sees:
// `[section]`, `[section "sub"]`, `[section.sub]`, settings on the same line as the header, keys
// without `=`, quoted values, escapes, comments and backslash continuation lines.

export interface ConfigEntry {
    section: string; // lower case
    subsection: string; // case kept (git treats "sub" as case-sensitive)
    key: string; // lower case
    value: string;
    line: number; // 1-based
}

export function parseGitConfig(text: string): ConfigEntry[] {
    const src = text.replace(/^\uFEFF/, '');
    const entries: ConfigEntry[] = [];
    let section = '';
    let subsection = '';
    let i = 0;
    let line = 1;
    const n = src.length;

    const skipSpaces = (): void => {
        while (i < n && (src[i] === ' ' || src[i] === '\t')) {
            i++;
        }
    };
    const skipToEol = (): void => {
        while (i < n && src[i] !== '\n') {
            i++;
        }
    };

    while (i < n) {
        skipSpaces();
        if (i >= n) {
            break;
        }
        const c = src[i];
        if (c === '\n') {
            i++;
            line++;
            continue;
        }
        if (c === '\r') {
            i++;
            continue;
        }
        if (c === '#' || c === ';') {
            skipToEol();
            continue;
        }
        if (c === '[') {
            i++;
            let name = '';
            while (i < n && /[A-Za-z0-9.\-]/.test(src[i])) {
                name += src[i++];
            }
            subsection = '';
            skipSpaces();
            if (src[i] === '"') {
                i++;
                while (i < n && src[i] !== '"' && src[i] !== '\n') {
                    if (src[i] === '\\' && i + 1 < n) {
                        i++;
                    }
                    subsection += src[i++];
                }
                if (src[i] === '"') {
                    i++;
                }
            }
            while (i < n && src[i] !== ']' && src[i] !== '\n') {
                i++;
            }
            if (src[i] === ']') {
                i++;
            }
            const dot = name.indexOf('.');
            if (dot >= 0 && subsection === '') {
                // Old style [section.sub]: the subsection is lower-cased by git.
                subsection = name.slice(dot + 1).toLowerCase();
                name = name.slice(0, dot);
            }
            section = name.toLowerCase();
            continue; // settings may follow on the same line
        }
        if (/[A-Za-z]/.test(c)) {
            const startLine = line;
            let key = '';
            while (i < n && /[A-Za-z0-9\-]/.test(src[i])) {
                key += src[i++];
            }
            skipSpaces();
            let value = '';
            if (src[i] === '=') {
                i++;
                value = readValue();
            } else {
                // Key without "=" means boolean true; anything else on the line is ignored.
                value = 'true';
                skipToEol();
            }
            entries.push({ section, subsection, key: key.toLowerCase(), value, line: startLine });
            continue;
        }
        // Something git would reject: skip the line.
        skipToEol();
    }
    return entries;

    function readValue(): string {
        skipSpaces();
        let out = '';
        let quoted = false;
        let pendingSpace = '';
        while (i < n) {
            const ch = src[i];
            if (ch === '\n') {
                break;
            }
            if (ch === '\r' && src[i + 1] === '\n') {
                i++;
                continue;
            }
            if (!quoted && (ch === '#' || ch === ';')) {
                skipToEol();
                break;
            }
            if (ch === '\\') {
                const next = src[i + 1];
                if (next === '\n') {
                    i += 2;
                    line++;
                    continue;
                }
                if (next === '\r' && src[i + 2] === '\n') {
                    i += 3;
                    line++;
                    continue;
                }
                out += pendingSpace;
                pendingSpace = '';
                const map: Record<string, string> = { n: '\n', t: '\t', b: '\b', '\\': '\\', '"': '"' };
                out += next !== undefined && next in map ? map[next] : (next ?? '');
                i += 2;
                continue;
            }
            if (ch === '"') {
                quoted = !quoted;
                i++;
                continue;
            }
            if (!quoted && (ch === ' ' || ch === '\t')) {
                pendingSpace += ch;
                i++;
                continue;
            }
            out += pendingSpace + ch;
            pendingSpace = '';
            i++;
        }
        return out;
    }
}

export interface RiskySetting {
    entry: ConfigEntry;
    name: string; // e.g. core.fsmonitor or alias.co
    why: string;
}

/** Settings that make git run a program, or pull in another config that might. */
export function riskySettings(entries: ConfigEntry[]): RiskySetting[] {
    const out: RiskySetting[] = [];
    for (const e of entries) {
        const name = e.subsection ? `${e.section}.${e.subsection}.${e.key}` : `${e.section}.${e.key}`;
        const why = whyRisky(e);
        if (why) {
            out.push({ entry: e, name, why });
        }
    }
    return out;
}

function whyRisky(e: ConfigEntry): string | undefined {
    const { section, subsection, key, value } = e;
    if (section === 'core' && subsection === '') {
        switch (key) {
            case 'hookspath': return 'moves the hooks folder, so git runs hooks from somewhere else';
            case 'fsmonitor': return value === '' || /^(false|no|off|0)$/i.test(value) ? undefined : 'runs a program on almost every git command';
            case 'sshcommand': return 'runs a program when git talks to a server';
            case 'pager': return 'runs a program to show git output';
            case 'editor': return 'runs a program when git asks for a message';
            case 'askpass': return 'runs a program when git asks for a password';
            case 'gitproxy': return 'runs a program when git connects';
        }
    }
    if (section === 'sequence' && key === 'editor') {
        return 'runs a program during rebase';
    }
    if (section === 'alias' && value.trim().startsWith('!')) {
        return 'an alias that runs a shell command';
    }
    if (section === 'filter' && ['clean', 'smudge', 'process'].includes(key)) {
        return 'runs a program when files are checked out or added';
    }
    if (section === 'diff' && ['textconv', 'command'].includes(key)) {
        return 'runs a program when you diff';
    }
    if (section === 'merge' && key === 'driver') {
        return 'runs a program when you merge';
    }
    if (section === 'credential' && key === 'helper') {
        return 'runs a program that receives your passwords';
    }
    if (section === 'include' && key === 'path') {
        return 'pulls in another config file';
    }
    if (section === 'includeif' && key === 'path') {
        return 'pulls in another config file';
    }
    if (section === 'uploadpack' && key === 'packobjectshook') {
        return 'runs a program when the repository is fetched from';
    }
    if (section === 'gpg' && key === 'program') {
        return 'runs a program to sign or check commits';
    }
    if (section === 'pager' || (section === 'interactive' && key === 'difffilter')) {
        return 'runs a program to show git output';
    }
    if ((section === 'difftool' || section === 'mergetool') && key === 'cmd') {
        return 'runs a program when the tool is used';
    }
    return undefined;
}
