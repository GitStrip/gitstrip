# How GitStrip works

What happens to an archive, folder or link from the moment you drop it on GitStrip, and why it is built the way it is. For the full list of rules, see [What GitStrip checks](rules.md).

- [The seven steps](#the-seven-steps)
- [How GitStrip avoids running anything itself](#how-gitstrip-avoids-running-anything-itself)
- [Hooks on other branches](#hooks-on-other-branches)
- [Why a safe list for git config](#why-a-safe-list-for-git-config)
- [Files that hide code](#files-that-hide-code)
- [Other branches, tags and stashes](#other-branches-tags-and-stashes)
- [Limits](#limits)

## The seven steps

1. **Pre-flight.** Before extracting anything, GitStrip lists the archive. Archives declaring more than 8 GB or 250,000 entries are refused. Names that would overwrite each other on a Mac (same name, or differing only in case or Unicode form) are warned about. For zips, GitStrip reads both file lists — the central directory and the local headers — with its own parser and with libarchive, and warns if they disagree.
2. **Extraction.** The system `bsdtar` extracts into a private temporary folder. It refuses absolute paths, `..` entries and writing through symbolic links, and GitStrip turns off restoring owners, extended attributes, ACLs, file flags and macOS metadata. Every archive inside is found by extension **and** by file signature (a zip renamed to `fonts.dat` is still found), pre-flighted and extracted the same way, up to 6 levels deep.
3. **Scan.** Every file is classified. Git folders (`.git` in any case, bare repositories, submodules in `.git/modules`, worktrees) are checked for hooks, links and config. Editor, AI and tool settings are matched by name. Every other file is checked by **content, not name**: text is scanned; known media and document formats are checked structurally; anything else that is not text and not a recognised format is flagged. Symbolic links are never followed.
4. **Review.** Each finding shows its contents as plain text, with invisible characters made visible (`⟦U+202E⟧`), a risk rating, and the lines that triggered it. Everything that can be stripped is stripped by default; keeping something takes two explicit confirmations that spell out the risk.
5. **Hold.** If the scan finds a live git hook, anything else rated high or critical that would run, or an archive crafted to fool extractors, the original is moved to GitStrip's holding area before you see the results. See [Holding area](using-the-app.md#holding-area).
6. **Strip and harden.** The chosen items are deleted (a symlinked hooks folder is replaced by an empty real folder). Then, regardless of findings, every git folder is hardened: **every config is rebuilt from a short safe list** (so settings GitStrip has never heard of are dropped too), every hooks folder is left empty (including `.sample` files), a linked `HEAD` is rewritten as a plain file, **executable permission is removed from every file** (scripts included — run `chmod +x` yourself on anything you have read), and pipes, sockets and device files are deleted. Changed nested archives are repacked from the innermost out, and the cleaned archive is given macOS's "downloaded from the internet" flag so Gatekeeper still asks before anything in it is opened.
7. **Verify.** The cleaned copy is **reopened from scratch**, every nested archive included, and scanned again. The result screen says whether anything was left.

The original archive is never modified, and nothing from it is ever executed.

## How GitStrip avoids running anything itself

Every check of the files on disk is a byte-level read. GitStrip never runs `npm`, a shell or any file from the archive, and never opens or renders the files it checks (images, PDFs and documents are parsed as bytes, not displayed). Hooks only run when **git** runs inside the repository.

The one exception is reading other branches, tags and stashes, which live compressed in git's object store. For that GitStrip runs git's read-only commands (`for-each-ref`, `cat-file`, `ls-files`) against a private shadow git folder it builds itself: a copy of the refs, links to the object folders, and a two-line config written by GitStrip. The repository's own config, hooks, alternates and info files are never used, nothing is checked out, and git is told to ignore your own git settings too. A test fills a repository's config and hooks with commands and checks that none of them run.

- Extraction is done by `/usr/bin/bsdtar` into a private temporary folder (0700), with path traversal, writing through links, owners, extended attributes, ACLs and file flags all refused.
- Symbolic links are never followed, so a link to `~/.ssh` is reported rather than read.
- Code is shown as plain text in SwiftUI text views; nothing interprets it.
- Evidence is stored as encrypted JSON text. Screenshots you add are re-encoded as PNG, which drops anything hidden in the original image.
- The [sandbox](sandbox.md) is the one feature that runs project code, and it does so only when you press **Run in Sandbox**, only inside a Linux virtual machine or container, and never on the Mac itself.
- The end-to-end tests that do run real git (to prove hooks fire from the original and not from the cleaned copy) use only the fake fixtures in [`TestFixtures/`](../TestFixtures/README.md), whose hooks print a marker line and exit, with your global git config switched off.

## Hooks on other branches

Git only ever runs hooks from the hooks folder, or from wherever `core.hooksPath` points, and repository config is not versioned. Hook files committed on another branch are just content: switching branches puts them on disk, but git will not run them unless something points `core.hooksPath` at them. GitStrip empties every hooks folder and rebuilds every config from the safe list, so checking out any branch of a cleaned repository is hook-free. Hook folders in the project (`.husky`, `.githooks`…) and hook-manager configs are removed too, and install scripts that would set `core.hooksPath` later are flagged (fixture 10).

When `core.hooksPath` points at husky's generated runner (`.husky/_`), GitStrip compares each file in it byte for byte with what husky 9 writes. Files that match are shown as one item for the folder; any file that differs, even by one byte, is listed on its own. The scripts the runner hands over to (`.husky/pre-commit` and the like) are listed as live hooks, because that is what git actually runs.

## Why a safe list for git config

Git has dozens of settings that run programs — `core.hooksPath`, `core.fsmonitor`, `core.sshCommand`, `core.pager`, `core.editor`, `credential.helper`, filter/diff/merge drivers, aliases, `gpg.program`, `sequence.editor`, `include.path`, `includeIf`… — and new git versions add more. GitStrip 1.0 removed known-bad settings, and that was bypassable (see [Bypasses found and fixed](bypasses.md)). GitStrip 2 keeps only settings that cannot run anything: repository format, `core` switches like `bare` and `ignorecase`, remotes with safe URLs, branch tracking, and submodule URLs. Everything else is dropped. A config you keep (with two confirmations) is left byte-for-byte as it was.

GitStrip's config parser follows git's own rules (settings on the same line as `[section]`, `[section.sub]`, quoted values, escapes, backslash continuation lines, byte-order marks, keys without `=`), so the scan sees what git sees.

## Files that hide code

Scammers do not need git. A project can carry its payload in any file the project's own code reads, and people who are told "just run `npm start`" never look. GitStrip's content checks are **default-deny**:

- **Text files** are scanned for long base64 and hex strings, which are decoded (forwards and reversed) and flagged if they turn out to be a program, archive, script or code with red flags; for direction-changing Unicode; and, for SVG, scripts and event handlers.
- **Recognised formats** are checked structurally: data after a PNG's `IEND`, a JPEG's end marker or a GIF's trailer; PDF JavaScript, auto-actions, launch actions and embedded files, including names written with `#xx` escapes and inside compressed object streams; Office macros.
- **Files whose contents do not match their name** — a `logo.png` that is a Mach-O program, a `data.json` that is a zip — are flagged critical.
- **Programs and double-clickable files** (`.command`, `.app`, `.pkg`, AppleScript, `.exe`…) are removed: a code review never needs them.
- **Anything else** that is not text and not a recognised format (images, fonts, audio, video, archives, databases…) is flagged as an opaque binary, because it could hold an encrypted payload GitStrip cannot see into.
- **Links** that point outside the project (for example to `~/.ssh/id_rsa`) are removed, so project code cannot read your secrets through them.
- **Source files** (`.js`, `.py`, `.sh`…) are not removed — they are the project — but high-confidence red flags (decode-and-run, pipe-to-shell, wallet extension IDs, credential paths, invisible characters) are shown as warnings.
- **Build output** (`.output`, `.nuxt`, `.next`…, and `dist`, `build` or `out` when the `package.json` beside it builds with a bundler such as Vite or webpack and the folder looks bundled) is one item, removed when you strip. Its files are still read: patterns are listed as a caution, and anything ordinary built code never does (reading SSH keys or browser passwords, persistence, pipe-to-shell, decode-and-run) makes the item high risk. A `dist` folder that `tsc` wrote is not treated as build output, so its files get the full source checks.

None of this makes the project's own code safe. It removes places code can hide **outside** the code you are about to read.

## Other branches, tags and stashes

A repository can look clean on the branch you are given and still carry a payload on another one. The scammer then asks you to switch ("the instructions are on the `docs` branch"), and `git checkout docs` puts editor tasks, hook folders, a vendored folder laid out as a git repository, or an archive onto disk.

![A test project whose current branch is clean but whose other branches hold a hidden git repository, a hook folder and an archive](media/screenshots/branch-light.webp)

- **Downloaded repositories.** After the normal scan, GitStrip reads every branch, remote-tracking branch, tag and stash, and the staging area, and checks them with the same rules: editor, AI-assistant and tool settings, hook folders, Python environments, folders laid out as git repositories, links pointing outside the project, and archives (found by name or contents, opened and scanned). It uses git's read-only commands against a private shadow copy of the refs, so the repository's own config and hooks are never used (see [How GitStrip avoids running anything itself](#how-gitstrip-avoids-running-anything-itself)).
- **Removed files that come back.** If GitStrip removes something git still tracks (a committed `.vscode`, say), `git checkout -- .`, `git stash` or `git reset --hard` restores it. GitStrip lists those files.
- **Linked repositories.** For GitHub, GitLab and Bitbucket links, GitStrip asks the host for the list of branches and downloads each one's snapshot (up to 20), scanning each fully, contents included.

GitStrip cannot remove what is stored in git's history, so these are warnings: the result names each branch and what it holds. Do not switch to those branches, pop those stashes or restore files. If git is not installed, GitStrip says the other branches were not checked.

## Limits

GitStrip lowers the risk of a booby-trapped archive; it cannot remove it. It cannot tell whether the project's own code is malicious, and its risk ratings are pattern matches. Read the code before you run it, and run untrusted projects only in the [sandbox](sandbox.md), a virtual machine or a throwaway account. The [residual risks](rules.md#residual-risks) list what GitStrip cannot cover.
