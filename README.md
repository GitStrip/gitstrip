# GitStrip: protection from fake job interview malware

<p align="center"><img src="docs/media/gitstrip-hero.svg" width="100%" alt="Don't take the bait: a recruiter's coding test can hide malware that runs the moment you use git. GitStrip finds the hooks, cuts them out, and leaves a clean copy that is safe to open."></p>

**A recruiter sent you a coding test, take-home task or GitHub repository? Check it with GitStrip before you open it, run `npm install`, or switch branches.**

[**Download GitStrip for macOS**](https://github.com/GitStrip/gitstrip/releases/latest) · free and open source · signed and notarised · macOS 14 or later on Apple silicon · [two-page overview (PDF)](docs/GitStrip-overview.pdf)

GitStrip is a free macOS app that protects software developers from the **fake job interview scam** (also tracked as *Contagious Interview*), where a "recruiter" hands you a project that installs malware the moment you use it. It checks an archive, project folder or repository link for anything that would run code on your Mac by itself — **malicious git hooks**, git settings that run commands, **VS Code tasks** that run when a folder opens, AI-assistant settings, npm install scripts and files that hide code — **before** you extract it, open it in an editor or run a single git command. Drag the file in, read what it finds (shown as plain text, never run), decide what to keep, and save a cleaned copy.

### Signs you are being targeted

- A recruiter contacts you on LinkedIn, Telegram, Discord, Slack or by email, often for a crypto, web3 or well-paid remote role, and moves quickly to a "technical test".
- The task arrives as a zip, a private repository or a link to a GitHub, GitLab or Bitbucket project, with instructions to clone it, run `npm install` / `npm start`, open it in VS Code, or **check out a different branch** (for example `git checkout docs`).
- There is time pressure: "finish it in the next hour", "run it so we can see it working".

Any one of these is reason to check the project with GitStrip first, and to run it only in GitStrip's sandbox.

### How the scam works

A "recruiter" sends a take-home task as a zip, and the repository inside has a malicious hook in `.git/hooks`. Git never copies hooks when you clone, but a zip carries the whole `.git` folder. So the first `git checkout`, `git commit` or `git pull` runs the attacker's code silently, as you, and it steals SSH keys, browser passwords and crypto wallets. The same tasks often carry VS Code tasks that run when the folder opens, AI-assistant settings that run commands, and payloads hidden in images or JSON for the project's own code to load.

### What GitStrip does

When GitStrip decides a file is malicious it **moves the original out of the way** into a holding area and tells you, recommending you delete it permanently (you can move it back if you insist). It can **watch your Downloads folder** from the menu bar and check new archives as they arrive. It can check a **GitHub, GitLab or Bitbucket link** without cloning it, **every branch included**. It keeps an encrypted **evidence record** of every archive (3 months by default) — the findings, plus who sent it, how, and screenshots you add — and turns it into one PDF report for the police or national fraud service (GitStrip lists the right ones for the country you choose), the job site, the platforms that can take the attack down, and your bank.

Because cleaned is not the same as safe to run, GitStrip can open the cleaned project in a **sandbox** — a Linux virtual machine or container that sees a copy of the project and nothing of your Mac — and it can **check your Mac** for traces of the malware these scams install.

GitStrip is free and open source under the [MIT licence](LICENSE), from District5 Ltd.

## Questions people ask

**Can cloning or checking out a repository run malware?** Cloning from GitHub never copies git hooks, but a zip of a repository carries the whole `.git` folder, hooks included, so the first `git checkout`, `git commit` or `git pull` can run the attacker's code. Checking out another branch can also bring editor tasks, hook folders, hidden repositories and archives that were not on the branch you were first shown — a common trick is a clean `main` and "now run `git checkout docs`". GitStrip checks every branch, tag and stash of a downloaded repository, and every branch of a linked one, and lists what each would bring (fixture 20).

**Is `npm install` safe on a take-home task?** Not until you have read the project: install scripts (`preinstall`, `postinstall`, `prepare`) run automatically, before any of your own commands. GitStrip shows them, and its sandbox lets you run the install in a Linux virtual machine that cannot see your files, keys or accounts.

**Can opening a folder in VS Code run code?** Yes: a task set to run when the folder opens, workspace settings, and the build steps some extensions run on their own. GitStrip removes the editor settings and warns about projects that editors build on open.

**I already ran it. What now?** Use another device to change your passwords and move any crypto, revoke SSH keys and access tokens, and run GitStrip's **Check This Mac** for traces of the malware these scams install. GitStrip's evidence record turns what happened into one PDF for the police, the job site and your bank.

## How it works

1. **Pre-flight.** Before extracting anything, GitStrip lists the archive. Archives declaring more than 8 GB or 250,000 entries are refused. Names that would overwrite each other on a Mac (same name, or differing only in case or Unicode form) are warned about. For zips, GitStrip reads both file lists — the central directory and the local headers — with its own parser and with libarchive, and warns if they disagree.
2. **Extraction.** The system `bsdtar` extracts into a private temporary folder. It refuses absolute paths, `..` entries and writing through symbolic links, and GitStrip turns off restoring owners, extended attributes, ACLs, file flags and macOS metadata. Every archive inside is found by extension **and** by file signature (a zip renamed to `fonts.dat` is still found), pre-flighted and extracted the same way, up to 6 levels deep.
3. **Scan.** Every file is classified. Git folders (`.git` in any case, bare repositories, submodules in `.git/modules`, worktrees) are checked for hooks, links and config. Editor, AI and tool settings are matched by name. Every other file is checked by **content, not name**: text is scanned; known media and document formats are checked structurally; anything else that is not text and not a recognised format is flagged. Symbolic links are never followed.
4. **Review.** Each finding shows its contents as plain text, with invisible characters made visible (`⟦U+202E⟧`), a risk rating, and the lines that triggered it. Everything that can be stripped is stripped by default; keeping something takes two explicit confirmations that spell out the risk.
5. **Hold.** If the scan finds a live git hook, anything else rated high or critical that would run, or an archive crafted to fool extractors, the original is moved to GitStrip's holding area before you see the results. See [Holding area](#holding-area).
6. **Strip and harden.** The chosen items are deleted (a symlinked hooks folder is replaced by an empty real folder). Then, regardless of findings, every git folder is hardened: **every config is rebuilt from a short safe list** (so settings GitStrip has never heard of are dropped too), every hooks folder is left empty (including `.sample` files), a linked `HEAD` is rewritten as a plain file, **executable permission is removed from every file** (scripts included — run `chmod +x` yourself on anything you have read), and pipes, sockets and device files are deleted. Changed nested archives are repacked from the innermost out, and the cleaned archive is given macOS's "downloaded from the internet" flag so Gatekeeper still asks before anything in it is opened.
7. **Verify.** The cleaned copy is **reopened from scratch**, every nested archive included, and scanned again. The result screen says whether anything was left.

The original archive is never modified, and nothing from it is ever executed.

### How GitStrip avoids running anything itself

Every check of the files on disk is a byte-level read. GitStrip never runs `npm`, a shell or any file from the archive, and never opens or renders the files it checks (images, PDFs and documents are parsed as bytes, not displayed). Hooks only run when **git** runs inside the repository.

The one exception is reading other branches, tags and stashes, which live compressed in git's object store. For that GitStrip runs git's read-only commands (`for-each-ref`, `cat-file`, `ls-files`) against a private shadow git folder it builds itself: a copy of the refs, links to the object folders, and a two-line config written by GitStrip. The repository's own config, hooks, alternates and info files are never used, nothing is checked out, and git is told to ignore your own git settings too. A test fills a repository's config and hooks with commands and checks that none of them run.

- Extraction is done by `/usr/bin/bsdtar` into a private temporary folder (0700), with path traversal, writing through links, owners, extended attributes, ACLs and file flags all refused.
- Symbolic links are never followed, so a link to `~/.ssh` is reported rather than read.
- Code is shown as plain text in SwiftUI text views; nothing interprets it.
- Evidence is stored as encrypted JSON text. Screenshots you add are re-encoded as PNG, which drops anything hidden in the original image.
- The sandbox is the one feature that runs project code, and it does so only when you press **Run in Sandbox**, only inside a Linux virtual machine or container, and never on the Mac itself.
- The end-to-end tests that do run real git (to prove hooks fire from the original and not from the cleaned copy) use only the fake fixtures in `TestFixtures/`, whose hooks print a marker line and exit, with your global git config switched off.

### Hooks on other branches

Git only ever runs hooks from the hooks folder, or from wherever `core.hooksPath` points, and repository config is not versioned. Hook files committed on another branch are just content: switching branches puts them on disk, but git will not run them unless something points `core.hooksPath` at them. GitStrip empties every hooks folder and rebuilds every config from the safe list, so checking out any branch of a cleaned repository is hook-free. Hook folders in the project (`.husky`, `.githooks`…) and hook-manager configs are removed too, and install scripts that would set `core.hooksPath` later are flagged (fixture 10).

### Why a safe list for git config

Git has dozens of settings that run programs — `core.hooksPath`, `core.fsmonitor`, `core.sshCommand`, `core.pager`, `core.editor`, `credential.helper`, filter/diff/merge drivers, aliases, `gpg.program`, `sequence.editor`, `include.path`, `includeIf`… — and new git versions add more. GitStrip 1.0 removed known-bad settings, and that was bypassable (see below). GitStrip 2 keeps only settings that cannot run anything: repository format, `core` switches like `bare` and `ignorecase`, remotes with safe URLs, branch tracking, and submodule URLs. Everything else is dropped. A config you keep (with two confirmations) is left byte-for-byte as it was.

GitStrip's config parser follows git's own rules (settings on the same line as `[section]`, `[section.sub]`, quoted values, escapes, backslash continuation lines, byte-order marks, keys without `=`), so the scan sees what git sees.

## Bypasses found and fixed

These were found by attacking GitStrip 1.0. Each has a fixture in `11-bypass-attempts.tar.gz` (or its own fixture) and a regression test. With real git, every one ran from the original archive and none ran from the cleaned copy.

| Bypass | 1.0 | Now |
|---|---|---|
| `.git/hooks` is a symbolic link to an ordinary project folder (`../docs/img`) | Missed; the hook ran from the "verified" copy | Link replaced with an empty real folder (`git-hooks-symlink`) |
| `[core] hooksPath = x` written on the header line | Missed | Parser handles it; config rebuilt (`git-config-formatting`) |
| `config.worktree` with `extensions.worktreeConfig` | Missed | File deleted, extension dropped (`git-config-worktree`) |
| Value continued onto the next line with `\` | Only the first line removed | Parser joins lines; config rebuilt |
| `.git/config` is a link to another file | Read through the link | Link deleted, config re-created from the safe list (`git-symlink`) |
| `.git` itself is a link to a git folder elsewhere | Missed | Link deleted (`git-folder-symlink`) |
| `[CORE] HooksPath` (upper case) | Handled | Still handled — the rebuild drops it regardless |
| A git setting GitStrip did not know about | Kept | Dropped — only safe-listed settings survive |
| Zip whose central directory and local headers name different files | Not checked | Detected and warned (`archive-differential`); the hidden hook is found and removed (fixture 14) |
| Entries whose names collide on a Mac (`hooks/` vs `HOOKS/`) | Not checked | Warned (`archive-name-collision`, fixture 15) |
| Payload hidden in an image, PDF, SVG, JSON or disguised file | Not checked | Default-deny content checks (fixture 13) |
| `.vscode`, `.idea`, AI-assistant, devcontainer and package-manager settings | VS Code tasks shown only | Removed (fixture 12) |

A second round, found while hardening 2.0 (fixtures 16 and 17, each confirmed with real git):

| Bypass | Before | Now |
|---|---|---|
| `core.worktree = ../../../../…` pointing outside the project: `git reset --hard` in the "cleaned" copy wrote files into another folder (it could drop a `~/.zshrc`) | Kept by the safe list | A worktree is only kept if it resolves inside the project (submodule git folders use `../../../lib`) |
| A git folder whose `HEAD` is a link into `refs/` (git accepts it), reached through a `.git` file | Not recognised as a git folder; its hook ran | Recognised; the link is rewritten as a plain `HEAD` |
| A whole repository inside `.vscode` (or any folder removed as a unit) | Survived if you kept `.vscode` | Git folders inside are always found and stripped |
| An extensionless `#!` script, which runs in Terminal on a double-click, with no Gatekeeper prompt because the cleaned copy had no download flag | Kept its executable bit | Every executable bit is removed, and the cleaned archive carries the download flag |
| `.tar.zst`, `.tar.lz4`, `.cpio`, `.xar`, `.cab`, ISO and other formats other tools extract | Refused at top level, removed when nested | Opened and checked like any other archive |
| Named pipes in a tar (can hang naive scanners) | Copied into the cleaned archive | Never opened; deleted |
| `.git/logs` mistaken for a git folder once detection was made more lenient | — | `HEAD` must look like a real git HEAD |
| A worktree whose `commondir` names a folder with no `HEAD` (git takes hooks and config from it) | Hook not reported; a `core.fsmonitor` in that folder's config was not rebuilt | Any folder a `commondir` or `.git` file points at is treated as a git folder |
| A `.git` file whose `gitdir:` path escapes through a symbolic link (`sub/link/..`) | Checked as plain text only | Checked both as written and with links followed |
| An archive GitStrip's extractor rejects but Archive Utility still opens (sizes that lie, damaged headers) | Error shown; file left in Downloads | Moved to the holding area (automatic checks) or offered a move, with a warning not to extract it another way |

## What it checks

Every rule lives in one place, [`Sources/GitStripCore/Loopholes.swift`](Sources/GitStripCore/Loopholes.swift), and the app's **What GitStrip checks** window and the tables below are generated from it. To add a rule, see [CONTRIBUTING.md](CONTRIBUTING.md).

"Removed" means stripped by default; "Warned" means shown for you to read but not changed; "Not covered" means GitStrip cannot help, and says so.

<!-- RULES:START -->
### Git

| ID | What | Risk | GitStrip |
|---|---|---|---|
| `git-hook` | **Hook files in a git folder** — Git runs files in .git/hooks automatically on commit, checkout, merge, push and more, as you, without asking. Git never copies hooks when cloning, so a hook inside a download was put there on purpose. | Caution | **Removed.** Every file in every hooks folder is deleted (including .sample files and hidden helpers), leaving an empty hooks folder — the same as a repository with no hooks. |
| `git-hooks-symlink` | **Hooks folder or hook file is a symbolic link** — If .git/hooks is a link to an ordinary project folder (for example docs/img), git runs whatever is in that folder, while .git/hooks looks empty to anyone who only lists it. | Critical | **Removed.** The link is deleted and replaced with an empty, real hooks folder. |
| `git-symlink` | **Other symbolic links inside a git folder** — Git does not create links inside .git. A linked config, HEAD or objects folder can make git read settings or files from elsewhere. | High risk | **Removed.** Every symbolic link inside a git folder is deleted. A deleted config is re-created from the safe list. |
| `git-folder-symlink` | **.git is a symbolic link** — A project whose .git is a link uses whatever git folder the link points at — including its hooks and config. | High risk | **Removed.** The link is deleted, so git no longer treats the folder as a repository. |
| `git-link-outside` | **.git file or commondir pointing outside the archive** — Worktrees and submodules use a small file (gitdir: … or commondir) to point at their git folder. If that is outside the archive, its hooks cannot be checked. | High risk | **Removed.** The pointer file is deleted. |
| `git-config` | **Repository config settings that run commands** — Many git settings run programs: core.hooksPath, core.fsmonitor, core.sshCommand, core.pager, core.editor, credential.helper, filter drivers, diff and merge drivers, shell aliases, gpg.program, include.path and more — and core.worktree can point checkout at a folder outside the project (for example your home folder, to drop a new ~/.zshrc). New ones appear in new git versions. | High risk | **Rebuilt.** Every repository config is rewritten from a short safe list (repository format, remotes, branches, submodule URLs and a few core switches). Anything not on the list is dropped, so settings GitStrip has never heard of are removed too. Unsafe remote URLs (ext::, option injection) are dropped. |
| `git-config-formatting` | **Config written in an unusual way** — Git accepts settings on the same line as their [section] header, values continued across lines with a backslash, and a byte-order mark. Simple scanners miss settings written like this. | High risk | **Rebuilt.** GitStrip's parser follows git's rules for these forms, and the rebuilt config is written in plain one-setting-per-line form. |
| `git-config-worktree` | **config.worktree files** — When extensions.worktreeConfig is on, git also reads config.worktree, which can hold core.hooksPath or core.fsmonitor. | High risk | **Removed.** Every config.worktree is deleted, and the setting that enables them is dropped by the rebuild. |
| `git-config-include` | **Config files pulled in with include.path** — include.path and includeIf load more settings from another file, which can contain any of the commands above. | High risk | **Removed.** The include line is dropped by the rebuild and included files inside the archive are deleted. |
| `git-alternates` | **Object alternates** — objects/info/alternates makes git read objects from another folder, which can make history look different from what is in the archive. | Caution | **Removed.** The alternates files are deleted. |
| `git-sequencer-state` | **Interrupted rebase, cherry-pick or revert** — A repository can arrive half-way through an interactive rebase. git status then tells you to run git rebase --continue, which carries out the saved to-do list, and an exec line in it runs any shell command. | High risk | **Removed.** The saved state (rebase-merge, rebase-apply, sequencer) is deleted, so there is nothing to continue. The to-do list is shown for you to read. |
| `git-history` | **Risky content on other branches, tags or stashes** — A common trick: the branch you are shown is clean, then you are asked to switch to another one (git checkout docs). That branch can bring editor tasks, hook folders, a hidden git repository or an archive onto disk. Files GitStrip removed but git still tracks also come back with git checkout -- ., git stash or git reset --hard. | Critical | **Warned.** Every branch, tag, stash and the staging area is read (with git, against a private copy of the repository's refs, with none of its settings or hooks) and checked with the same rules, archives included. GitStrip cannot remove what is stored in git's history, so it lists what is where: do not switch to those branches or restore files. |
| `git-history-unchecked` | **Other branches that could not be checked** — Without git on the Mac, or with a damaged repository, GitStrip cannot read the other branches, tags and stashes. | Caution | **Warned.** Shown so you know they were not checked. Do not switch branches or restore files in that repository. |
| `git-attributes-filter` | **.gitattributes filter, diff and merge drivers** — .gitattributes can name filter, diff or merge drivers that run on checkout and diff. They only run if the config defines them. | Info | **Rebuilt.** Neutralised by the config rebuild, which drops every driver definition. .gitattributes itself is left alone. |
| `project-hook-folder` | **Hook folders kept in the project (.husky, .githooks…)** — Files here become live hooks as soon as something sets core.hooksPath to the folder — husky does this on npm install, and so can a malicious install script. They may also arrive on another branch. | Caution | **Removed.** The hook files are deleted. |
| `hook-manager-config` | **Hook manager configuration** — pre-commit, lefthook and simple-git-hooks install and run git hooks from their config file once set up. | Caution | **Removed.** The config file is deleted. |
| `gitmodules-url` | **Suspicious submodule URLs in .gitmodules** — Submodule URLs using ext:: or starting with a dash have been used for command execution in older git versions. | High risk | **Warned.** Shown for you to read. Keep git up to date and do not run git submodule update on an untrusted project. |

### Archives

| ID | What | Risk | GitStrip |
|---|---|---|---|
| `nested-archive` | **Archives inside the archive** — A hooked repository can be hidden in a zip inside a tar inside a 7z, or in a file renamed to look like data. | High risk | **Removed.** Archives are found by extension and by file signature, opened up to 6 levels deep, cleaned and repacked in place. |
| `nested-archive-unreadable` | **Nested archives that cannot be opened** — A password-protected or damaged archive cannot be checked and could contain anything. | High risk | **Removed.** Deleted from the cleaned copy. |
| `archive-path-traversal` | **Entries that write outside the extraction folder** — Entries named ../something or /absolute/path try to write files outside the folder you extract to. | Critical | **Refused.** bsdtar refuses these entries and GitStrip refuses the archive. |
| `archive-differential` | **Zip that unpacks differently in different tools** — A zip names each file twice: in the central directory at the end and in a local header before the file's data. A crafted zip can name a harmless file in one place and .git/hooks/post-checkout in the other, so unzip shows one thing while Finder or a streaming tool writes a live hook. | Critical | **Warned.** GitStrip reads both lists itself and with libarchive, and warns if they differ. It extracts and checks the local-header names (what Finder's Archive Utility writes), so hidden hooks are found and removed. The cleaned copy is consistent; never extract the original with another tool. |
| `archive-name-collision` | **Duplicate or case-colliding names** — Two entries with the same name, or names that differ only in upper/lower case, overwrite each other on a Mac. Which one wins depends on the tool. | High risk | **Warned.** GitStrip compares names the way macOS does (ignoring case and Unicode form) and warns. The cleaned copy contains only the files GitStrip extracted and checked. |
| `archive-unreadable` | **Archives built to break scanners** — An archive that a scanner's extractor rejects (sizes that lie, damaged headers, odd encodings) can still open in Archive Utility or unzip. If the scanner just gives up, the person opens it another way and the hooks are back. | High risk | **Warned.** Treated as suspicious, not as a simple error. Automatic checks move it to the holding area; an archive you open yourself gets a Move to Holding Area button and a warning not to extract it another way. Archives that are merely too large are left alone. |
| `archive-formats` | **Less common archive formats** — Archive Utility and other tools open zstd, lz4, lzip, cpio, xar, cab, ISO, ar and Java/Python/VS Code package formats. A hooked repository in one of these is just as live once extracted. | High risk | **Removed.** GitStrip opens every format the system's libarchive reads, found by name or by signature. A nested file in a format it cannot read is removed as an opaque binary; a top-level one is refused. |
| `browser-auto-extract` | **Browsers that unpack downloads by themselves** — Safari's "Open 'safe' files after downloading" unpacks zips straight into Downloads, so the hooked folder is on disk before anyone looks at it. | High risk | **Warned.** With automatic checks on, GitStrip also checks new folders in Downloads that look like projects and moves malicious ones to the holding area. Turning the Safari setting off is still safer. |
| `archive-size` | **Archive bombs** — A small archive can expand to enormous sizes or millions of files to fill the disk or hang tools. | High risk | **Refused.** Archives declaring more than 8 GB or 250,000 entries are refused (sizes are as declared by the archive). |

### Editors, AI assistants and tools

| ID | What | Risk | GitStrip |
|---|---|---|---|
| `vscode` | **VS Code workspace settings (.vscode, *.code-workspace)** — Tasks can run when the folder opens; settings can point VS Code at a different git, shell or interpreter; mcp.json can start programs. None of this is needed to read code. | Caution | **Removed.** Deleted from the cleaned copy. |
| `jetbrains` | **JetBrains project settings (.idea)** — Run configurations, startup tasks and external tools can run programs when the project is opened or built. | Caution | **Removed.** Deleted from the cleaned copy. |
| `other-editors` | **Other editor project settings** — Fleet, Zed, Nova and Sublime project files can define tasks and tool paths. | Caution | **Removed.** Deleted from the cleaned copy. |
| `devcontainer` | **Dev container definitions** — postCreateCommand and similar run commands, and can mount your files, when an editor offers to reopen the project in a container. | Caution | **Removed.** Deleted from the cleaned copy. |
| `ai-assistant` | **AI coding assistant configuration** — Claude Code, Cursor, Windsurf, Continue, Gemini and Codex settings can define hooks and MCP servers that run commands, and instruction files can carry prompt injection. | High risk | **Removed.** Deleted from the cleaned copy. |
| `shell-env` | **Directory environment tools (.envrc, mise)** — direnv and mise run shell code when you cd into the folder (once allowed). | High risk | **Removed.** Deleted from the cleaned copy. |
| `package-manager-config` | **Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs)** — yarnPath runs a JavaScript file on every yarn command; .pnpmfile.cjs runs on install; .npmrc can change the shell used for scripts or the registry packages come from. | High risk | **Removed.** Deleted from the cleaned copy, along with bundled yarn releases. |
| `node-modules` | **Bundled node_modules** — Prebuilt dependencies can contain anything, and are run by npm start, tests and editors. A real project never needs to ship them. | High risk | **Removed.** Deleted from the cleaned copy. npm install recreates it from the registry. |
| `python-venv` | **Bundled Python environments (.venv, venv, conda)** — A virtual environment holds installed packages, and a small .pth file inside it runs Python code every time that environment's Python starts. VS Code's Python extension finds a .venv in the folder and starts it to read its version — just from opening the folder. A real project never needs to ship one. | High risk | **Removed.** Found by name (.venv, venv) and by contents (pyvenv.cfg, conda-meta), and deleted from the cleaned copy. pip install recreates it. The .pth files it held are shown in the report. |
| `cargo-config` | **Cargo settings (.cargo)** — .cargo/config.toml can name a wrapper program that Cargo runs instead of the compiler, or a runner for every cargo run and cargo test. VS Code's Rust extension runs cargo check by itself when the folder opens. | High risk | **Removed.** Deleted from the cleaned copy. Building without it uses Cargo's normal settings. |
| `gradle-wrapper-url` | **Gradle wrapper downloading Gradle from elsewhere** — gradle/wrapper/gradle-wrapper.properties says where to download Gradle itself. IntelliJ and Android Studio fetch and run it when they import the project, and so does ./gradlew. Pointed at the attacker's server, the whole build tool is theirs. | Critical | **Removed.** A wrapper whose distributionUrl is not https://services.gradle.org/distributions/ is deleted from the cleaned copy; the IDE then uses a Gradle it trusts. |
| `editor-auto-build` | **Projects that editors build as soon as they are opened** — Opening a Rust project in VS Code runs its build.rs and code-generating macros (the Rust extension checks the project by itself), and opening a Gradle project in IntelliJ or Android Studio runs its build scripts. That is the project's own code, running before you have chosen to run anything — even with .vscode and .idea removed. | High risk | **Warned.** Shown with the build code, for you to read. Not changed, because it is part of the project. When the editor asks whether you trust the folder, choose Restricted Mode (VS Code) or Preview in Safe Mode (IntelliJ) until you have read it. |
| `npm-lifecycle` | **npm install scripts** — preinstall, install, postinstall and prepare run automatically on npm, yarn or pnpm install. | Caution | **Warned.** Shown with the script files they run. Not changed, because package.json is part of the project. |

### Files that hide code

| ID | What | Risk | GitStrip |
|---|---|---|---|
| `disguised-file` | **Files whose contents do not match their name** — A "logo.png" or "data.json" that is really a program, script or archive. Project code can load and run it while it looks like an asset. | Critical | **Removed.** Found by comparing the file signature with the extension. Deleted from the cleaned copy. |
| `embedded-executable` | **Compiled programs in the project** — Mach-O, ELF or Windows programs inside a source project are rarely needed for a review and can be run by scripts or the app. | High risk | **Removed.** Deleted from the cleaned copy. |
| `image-appended-data` | **Data hidden after the end of an image** — Extra bytes after a PNG's IEND, a JPEG's end marker or a GIF's trailer are invisible in image viewers. Malware uses them to carry a second stage that project code extracts and runs. | High risk | **Removed.** Deleted from the cleaned copy. The hidden data is shown (as readable strings) in the report. |
| `svg-script` | **SVG images with scripts** — SVG is XML and can contain <script>, event handlers and javascript: links that run when the image is opened in a browser or served by the app. | High risk | **Removed.** Deleted from the cleaned copy. |
| `pdf-active-content` | **PDFs with JavaScript, auto-actions or embedded files** — /JavaScript, /OpenAction, /AA, /Launch, /EmbeddedFile, /RichMedia and /XFA let a PDF run script, open programs or carry hidden files. | High risk | **Removed.** GitStrip reads the raw PDF (it never renders it), decodes #-escaped names and inflates compressed streams to find these. Deleted from the cleaned copy. |
| `office-macros` | **Office documents with macros** — Word, Excel and PowerPoint macros (vbaProject.bin, .docm/.xlsm/.pptm, VBA in old .doc/.xls files) run code when enabled. | High risk | **Removed.** Deleted from the cleaned copy. |
| `macos-runnable` | **Double-clickable programs and scripts** — .command, .tool, .app, .pkg, .dmg, AppleScript, .terminal and location files on a Mac (and .exe, .bat, .ps1, .vbs, .lnk on Windows) run or open programs when double-clicked. | High risk | **Removed.** Deleted from the cleaned copy. |
| `encoded-payload` | **Encoded payloads in text files** — A long base64 or hex string (sometimes reversed) in a JSON, CSS, Markdown or other text file that decodes to a program, archive, script or code. Project code decodes and runs it. | Critical | **Removed.** Every text file is checked: long encoded strings are decoded forwards and backwards and inspected. Data files containing one are deleted; source files are flagged (see suspicious source). |
| `hidden-unicode` | **Direction-changing characters in text files** — Bidirectional control characters make text display in a different order from how programs read it ("Trojan Source"). | High risk | **Removed.** Data files containing them are deleted; source files are flagged. Every character is shown as ⟦U+XXXX⟧ in the viewer. |
| `opaque-binary` | **Binary files GitStrip cannot recognise** — Anything that is not text and not a known format (images, fonts, audio, video, PDF, Office, archives) could hold encrypted or custom-packed payloads. | Caution | **Removed.** Default-deny: unrecognised binary files are deleted from the cleaned copy. |
| `symlink-outside` | **Links that point outside the project** — A project file that is really a link to ~/.ssh/id_rsa, ~/.aws/credentials or a browser profile makes the project's own code read your secrets when it loads its "config" — and a link can redirect where files are written. | Critical | **Removed.** Every symbolic link whose target is outside the project (absolute paths, ~ or ../ escapes) is deleted. |
| `deceptive-filename` | **Deceptive file names** — Names with direction-changing or control characters, or long runs of spaces, can make "photo‮gpj.app" look like "photoppa.jpg" or hide the real extension. | High risk | **Removed.** Deleted from the cleaned copy. |
| `exec-permissions` | **Executable permissions** — An executable bit lets a file run with ./name — and an extensionless #! script opens in Terminal and runs when double-clicked. Copies made by tools often lose the download flag that makes macOS ask first. | Caution | **Removed.** Executable permission is removed from every file in the cleaned copy, #! scripts included, and the cleaned archive is flagged as downloaded so macOS still asks before opening what is extracted from it. Run chmod +x yourself on a script you have read. |
| `special-files` | **Pipes, sockets and device files** — A tar can carry named pipes and similar special files. Reading one blocks forever, which can hang scanners and editors, and source code never needs them. | Caution | **Removed.** Never opened by GitStrip, and deleted from the cleaned copy. |
| `macos-metadata` | **macOS metadata files (__MACOSX, ._*)** — AppleDouble files carry extended attributes and resource forks that some tools restore — a place to tuck data out of sight. | Info | **Removed.** Deleted from the cleaned copy; extraction never applies them. |
| `suspicious-source` | **Source code with high-confidence red flags** — Project code that decodes and runs hidden payloads, pipes downloads into a shell, references wallet extensions or credential files, or contains invisible characters. | Critical | **Warned.** Only critical patterns are reported, to avoid noise. Not changed — read the flagged lines before running anything. |

### Residual risks

| ID | What | Risk | GitStrip |
|---|---|---|---|
| `residual-project-code` | **Malware in the project's own code** — Fake interview tasks often hide the payload in the application itself — server start-up code, tests or build scripts — so it runs when you run the project. | Critical | **Not covered.** Read the code before running it, and run it only with “Try It in a Sandbox”: a Linux container that sees a copy of the project and nothing of your Mac. |
| `residual-dependencies` | **Malicious dependencies** — npm install can fetch typosquatted or compromised packages named in package.json. | High risk | **Not covered.** Check unfamiliar dependencies, and run npm install only inside GitStrip's sandbox (or with --ignore-scripts). |
| `residual-original-archive` | **Using the original archive** — Only the cleaned copy is safe. Extracting the original with any tool brings everything back. | High risk | **Not covered.** Delete the original after cleaning, or keep it zipped as evidence. |
| `residual-kept` | **Items you chose to keep** — Anything you keep stays in the cleaned copy and can run. | High risk | **Not covered.** Listed on the result screen. |
| `residual-git-version` | **Bugs in git itself** — Old git versions have had bugs that let a malicious repository run code on clone or checkout (for example CVE-2024-32002). | High risk | **Not covered.** Keep git up to date. |
| `residual-heuristics` | **Risk ratings are pattern matches** — A low rating does not mean safe: patterns can be evaded. Removal does not depend on the rating. | Info | **Not covered.** Everything listed is removed by default, whatever its rating. |
| `residual-viewer-exploits` | **Exploits in image and PDF viewers** — A crafted image, font or PDF can attack a bug in the program that opens it. GitStrip never renders the files it checks, but your viewer will. | Caution | **Not covered.** Keep macOS and your apps up to date; avoid opening documents that came with an untrusted project. |
| `residual-disk-images` | **Disk images and installers** — .dmg disk images and .pkg installers can contain anything, and installers run scripts as administrator. | High risk | **Not covered.** Removed when found inside an archive; a top-level one is refused. Do not open disk images or installers from a job contact. |
| `residual-race` | **Running something before the check finishes** — Automatic checks start once a download has finished. Anything opened or extracted with another tool before GitStrip has moved the file can already have run. | Caution | **Not covered.** Wait for GitStrip's notification before touching a new download. |
| `residual-other-runners` | **Things you run yourself** — Makefiles, docker-compose files, shell scripts and README instructions run whatever they contain when you run them. | Caution | **Not covered.** Read before you run. |

### Content rules (risk ratings)

Pattern rules that rate what a hook, config or file contains. They only affect the rating; removal never depends on them.

| ID | Flags | Severity |
|---|---|---|
| `pipe-to-shell` | **Downloads code and runs it straight away** — Fetches something from the internet and pipes it into a shell or interpreter. Whatever the server sends is run with your permissions, and it can change at any time. | Critical |
| `decode-and-run` | **Decodes hidden code and runs it** — Turns an encoded blob back into code and runs it immediately, so the real instructions never appear in the file. | Critical |
| `credentials` | **Touches passwords, keys or crypto wallets** — Refers to places where secrets live: SSH keys, cloud credentials, the macOS keychain, browser password stores or crypto wallet extensions. Stealing these is the main goal of fake-interview malware. | Critical |
| `persistence` | **Tries to keep running after reboot** — Writes to Launch Agents, cron, login items or your shell start-up files, so it keeps running even after the project is deleted. | Critical |
| `gatekeeper` | **Switches off macOS security checks** — Removes the quarantine flag or disables Gatekeeper so that downloaded programs run without the usual warning. | Critical |
| `destructive` | **Deletes files on a large scale** — Removes your home folder, the whole disk or the project history. | Critical |
| `network` | **Talks to the internet** — Makes network requests. A git hook has no ordinary reason to download or upload anything. | High risk |
| `raw-ip` | **Contacts a server by bare IP address** — Uses a numeric IP address instead of a domain name, which is typical of throwaway malware servers. | High risk |
| `obfuscation` | **Hides what it does (encoding or obfuscation)** — Decodes base64, hex or character codes at run time. Legitimate hooks are written in plain text; hiding the code is a strong warning sign. | High risk |
| `dynamic-exec` | **Runs code it builds or receives at run time** — Uses eval, child processes or one-line interpreters to run code that is not visible in the hook itself. | High risk |
| `background` | **Keeps running in the background** — Detaches from the git command so it can carry on after git finishes, out of sight. | High risk |
| `drop-and-run` | **Writes a file and makes it executable** — Creates files in hidden or temporary folders and marks them as runnable — a common way to drop a second-stage program. | High risk |
| `secrets-env` | **Reads tokens from your environment** — Reads environment variables, where API tokens and cloud keys are often kept. | High risk |
| `privilege` | **Asks for administrator rights** — Runs commands with sudo or asks for your password. | High risk |
| `anti-forensics` | **Covers its tracks** — Deletes itself, clears shell history or hides output, so you are less likely to notice it ran. | High risk |
| `enables-hooks` | **Switches git hooks on from a folder in the project** — Sets core.hooksPath, so files in an ordinary project folder (possibly from another branch) become live git hooks. This is how hooks that git never copies can be armed after you clone or install. | High risk |
| `hook-manager` | **Uses a git hook manager** — Husky, lefthook, simple-git-hooks and pre-commit install git hooks automatically. They are legitimate tools, but whatever hooks they install will run on your git commands. | Caution |
| `starts-programs` | **Configures programs to start automatically** — Defines commands, hooks or MCP servers that an editor or AI assistant starts for you, or a task that runs when the folder opens. | High risk |
| `tool-path-override` | **Points a tool at a different program** — Settings that replace the git, shell, interpreter or package-manager binary an editor or tool runs, or load JavaScript on every package-manager command. | High risk |
| `package-install` | **Installs packages** — Installs software from a package registry when the hook runs, which can pull in anything. | Caution |
| `recon` | **Collects information about your computer** — Reads your user name, host name or system details — often the first thing malware sends home. | Caution |
| `hidden-characters` | **Contains invisible or direction-changing characters** | High risk |
<!-- RULES:END -->

## Files that hide code

Scammers do not need git. A project can carry its payload in any file the project's own code reads, and people who are told "just run `npm start`" never look. GitStrip's content checks are **default-deny**:

- **Text files** are scanned for long base64 and hex strings, which are decoded (forwards and reversed) and flagged if they turn out to be a program, archive, script or code with red flags; for direction-changing Unicode; and, for SVG, scripts and event handlers.
- **Recognised formats** are checked structurally: data after a PNG's `IEND`, a JPEG's end marker or a GIF's trailer; PDF JavaScript, auto-actions, launch actions and embedded files, including names written with `#xx` escapes and inside compressed object streams; Office macros.
- **Files whose contents do not match their name** — a `logo.png` that is a Mach-O program, a `data.json` that is a zip — are flagged critical.
- **Programs and double-clickable files** (`.command`, `.app`, `.pkg`, AppleScript, `.exe`…) are removed: a code review never needs them.
- **Anything else** that is not text and not a recognised format (images, fonts, audio, video, archives, databases…) is flagged as an opaque binary, because it could hold an encrypted payload GitStrip cannot see into.
- **Links** that point outside the project (for example to `~/.ssh/id_rsa`) are removed, so project code cannot read your secrets through them.
- **Source files** (`.js`, `.py`, `.sh`…) are not removed — they are the project — but high-confidence red flags (decode-and-run, pipe-to-shell, wallet extension IDs, credential paths, invisible characters) are shown as warnings.

None of this makes the project's own code safe. It removes places code can hide **outside** the code you are about to read.

## Other branches, tags and stashes

A repository can look clean on the branch you are given and still carry a payload on another one. The scammer then asks you to switch ("the instructions are on the `docs` branch"), and `git checkout docs` puts editor tasks, hook folders, a vendored folder laid out as a git repository, or an archive onto disk.

- **Downloaded repositories.** After the normal scan, GitStrip reads every branch, remote-tracking branch, tag and stash, and the staging area, and checks them with the same rules: editor, AI-assistant and tool settings, hook folders, Python environments, folders laid out as git repositories, links pointing outside the project, and archives (found by name or contents, opened and scanned). It uses git's read-only commands against a private shadow copy of the refs, so the repository's own config and hooks are never used (see [How GitStrip avoids running anything itself](#how-gitstrip-avoids-running-anything-itself)).
- **Removed files that come back.** If GitStrip removes something git still tracks (a committed `.vscode`, say), `git checkout -- .`, `git stash` or `git reset --hard` restores it. GitStrip lists those files.
- **Linked repositories.** For GitHub, GitLab and Bitbucket links, GitStrip asks the host for the list of branches and downloads each one's snapshot (up to 20), scanning each fully, contents included.

GitStrip cannot remove what is stored in git's history, so these are warnings: the result names each branch and what it holds. Do not switch to those branches, pop those stashes or restore files. If git is not installed, GitStrip says the other branches were not checked.

## Holding area

When GitStrip judges a file malicious — anything rated high or critical that it would strip, **any live git hook** (git never copies hooks when cloning, so one inside a download was put there on purpose, and an innocent-looking hook can start code kept elsewhere), or an archive crafted to show different files to different tools — it moves the original out of Downloads (or wherever it was) **before** showing you the results, and says so:

- It goes to `~/Library/Application Support/GitStrip/Quarantine/<id>/original.held`. The `.held` name means a double-click will not open it, and the file is made read-only.
- **Deleting it permanently is recommended.** The evidence record already holds everything a report needs.
- **Move Back…** puts it where it was (renaming it " (restored)" if something else has taken the name), after a warning. **Restore To…** in the Evidence window lets you pick a folder.
- **Export Sample…** saves a copy inside a zip encrypted with the password `infected`, the standard way to hand malware to the police, a security team or researchers (MalwareBazaar, VirusTotal, antivirus vendors). Nothing can extract or run it by accident while it stays zipped, and a README inside lists the hashes and findings.
- Anything left in the holding area is deleted after the retention period (3 months by default), unless its evidence record is marked **Keep until I delete it**.

A folder you drop on GitStrip yourself is not moved automatically; **Move Folder to Holding Area** is offered instead. Folders found by the Downloads watcher are moved.

## Automatic checks (Downloads watcher)

GitStrip can stay in the menu bar and check new downloads as they land. It is on by default and can be turned off in the window, the menu bar or **Settings**.

- **What it watches:** Downloads (optionally the Desktop) for new archives — by name or by file signature — and for new folders that look like projects. Safari unpacks zips by itself unless you turn off *Safari ▸ Settings ▸ General ▸ "Open 'safe' files after downloading"*.
- **When it checks:** only once a download has stopped changing for two seconds. Partial files (`.crdownload`, `.download`, `.part`…) are ignored.
- **One at a time:** checks run in sequence, and an automatic check refuses anything declaring more than 2 GB.
- **If it finds something malicious:** the file is moved to the holding area, a notification appears, and the results open. If you are busy with another file, the detection waits in a queue (shown in the menu bar and the red banner).
- **If the file is fine:** nothing happens, unless you turn on notifications for clean files.
- **Staying on:** with automatic checks on, closing the window leaves GitStrip running in the menu bar. **Open GitStrip at login** keeps it on after a restart.
- **What it ignores:** files GitStrip put there itself — restored originals and saved cleaned copies.

macOS asks once for permission to access Downloads and to show notifications. If notifications are off, Settings and the menu bar menu say so, with a button that opens GitStrip's page in System Settings ▸ Notifications. Clicking a notification opens that detection; one already on screen goes back in the queue (the menu bar menu lists waiting detections under **Review**).

## Checking a link

Scammers often send a repository link rather than a zip, and opening a clone in VS Code or Cursor can run its tasks before you have looked at anything. **Check a Link…** (⌘L, or drop a web link on the window) downloads the host's own snapshot of one branch — `codeload.github.com/<owner>/<repo>/zip/<ref>`, GitLab's `/-/archive/` and Bitbucket's `/get/` — or the file a direct link points to, into a private folder, and checks it like any other archive. Nothing is cloned and git is never run; the request carries no cookies or personal details. A snapshot has no `.git` folder, so it has no hooks of its own; the check covers editor tasks, package scripts, AI-assistant settings and hidden code. Give the branch they told you to use: scammers sometimes keep the default branch clean. The link goes into the evidence record and the PDF. `gitstrip-scan <link> [--ref <branch>]` does the same from the command line.

## Before you run it: the sandbox

GitStrip removes what runs **by itself**. The project's own code — and the packages `npm install` downloads — still run when you start it, and in fake interviews that is where the malware usually is. **Try It in a Sandbox…** (on the result screen, or *File ▸ Try a Project in a Sandbox…*) runs the project inside a Linux virtual machine or container instead:

- **Built in (macOS 26 or later): nothing to install.** GitStrip's helper, `gitstrip-vm` (inside the app, in `Contents/Helpers`), starts a new Linux virtual machine for each run with Apple's [Containerization](https://github.com/apple/containerization) framework. The machine has its own Linux kernel, so even a kernel exploit in the project's code stays inside it. The first run downloads a Linux kernel (reused from Apple's `container` tool if that is installed, otherwise taken from the [Kata Containers 4.3.1 release](https://github.com/kata-containers/kata-containers/releases/tag/4.3.1), which is a 676 MB download), a small init image from Apple and the image you chose, all checked against pinned checksums. Later runs start in about a second. They live in `~/Library/Application Support/GitStrip/VM/`. The machine gets its own address on a private network that only this Mac can reach, such as `192.168.64.2`, and GitStrip links to the project's web server there. The helper is the only part of GitStrip with an entitlement, `com.apple.security.virtualization`.

- GitStrip copies the cleaned project into `~/Library/Application Support/GitStrip/Sandboxes/<name>-<date>/project`. You type a command — it suggests one from the project, such as `npm install && npm start` — and GitStrip runs it **inside** the container and shows the output in its own window, with a field for answering prompts and a Stop button. It runs the container tool directly, so it does not depend on Terminal or on your shell's start-up files.
- For an interactive shell, *More ▸ Copy Command for an Interactive Shell* gives a command to paste into any terminal; it runs `start-sandbox.command`, written next to the project copy.
- The container sees only that copy. It does not get your home folder, keychain, SSH agent, git credentials, `.gitconfig`, environment variables, browsers or wallets. It runs as an unprivileged user with every Linux capability dropped and limits on memory and CPU; with Docker and Podman also `no-new-privileges` and a process limit. Apple's `container` tool (1.x; older versions lack these flags and run without them) runs each container in its own lightweight virtual machine.
- With a container tool, common development ports (3000, 4200, 5000, 5173, 8000, 8080) are published on **127.0.0.1 only**, so you can open the app in your browser but nobody on your network can reach it. Ports already in use on the Mac are skipped. The built-in sandbox's machine has its own address on a network only this Mac can reach, so nothing is published and no port can clash.
- Internet access is on by default (needed for `npm install`) and can be switched off (all three tools; very old versions of Apple's tool cannot). With it on, malicious code can still download more code and contact its owners, but it finds nothing of yours to steal.
- Each run gets a new container, deleted when the command ends or you press Stop (or type `exit` in an interactive shell). Code in the container can change the project copy, so when a run ends GitStrip checks the copy again and removes any git hooks, git config commands, editor or AI-assistant settings and other auto-run files the project wrote into it (node_modules and executable bits are left, so the next run still works). *Show Sandbox Folder* re-checks first too. Still treat the copy as untrusted: its code is whatever the project left there.
- Images: Node.js LTS (which also has Python 3 and git), Python, Go, Ruby, PHP with Composer.

This is deliberately **not** a VS Code dev container. A dev container is a container described by `.devcontainer/devcontainer.json` that VS Code opens the project inside — but VS Code forwards your git credentials, SSH agent and `.gitconfig` into it by default, which is exactly what interview malware is after.

**Container tools.** On macOS 14 and 15 (and if you prefer one), GitStrip uses a container tool instead: [Apple's `container`](https://github.com/apple/container/releases) (recommended on Apple silicon), [Docker Desktop](https://www.docker.com/products/docker-desktop/), [OrbStack](https://orbstack.dev), [Podman Desktop](https://podman-desktop.io) or [Colima](https://github.com/abiosoft/colima). With Homebrew, `brew install container` or `brew install podman` is enough: GitStrip starts Apple's container service (and installs its kernel) or creates and starts the Podman machine itself on first use. GitStrip finds whichever is installed. With none, it explains the options and suggests a cloud development environment with none of your accounts signed in, or a throwaway virtual machine — it never falls back to running the project on the Mac.

## Check this Mac

*Help ▸ Check This Mac for Signs of Malware…* (also in **Already ran it?**) is a read-only look for traces of the malware families used in fake-interview scams: BeaverTail and InvisibleFerret (`~/.n2`, `~/.sysinfo`, `~/.pyp`…), the ClickFake Interview / GolangGhost files in `/var/tmp`, FlexibleFerret's launch agents (`com.zoom.plist` pretending to be Zoom, `com.driver9990as7tpatch.plist`) and fake apps, shell start-up files and cron jobs that download and run code, running programs and network connections that match, and projects in Downloads, Desktop, Documents and common code folders whose `.vscode/tasks.json` runs code when the folder is opened. It changes nothing and needs no password. Specific indicators come from published research (Objective-See, eSentire, Unit 42, Sekoia, SentinelOne, Jamf — listed in `MacCheck.sources`); generic checks are reported as "worth a look", not as proof. It is not an antivirus, and finding nothing does not prove the Mac is clean. Results can be added to the evidence report. `gitstrip-scan --check-mac` runs the same check.

## Getting it taken down

Police reports rarely get a repository or fake profile removed quickly; the platforms do. The Evidence window, the result screen and the PDF list the places that apply to each record — GitHub, GitLab or Bitbucket abuse reports for the repository, LinkedIn's job-advert and fake-profile reports, Discord, npm and PyPI malware reports for packages, Google Safe Browsing for malicious web addresses, MalwareBazaar for the sample, and a VirusTotal lookup by SHA-256 (only the hash is sent, and only when you click). The list is in `Sources/GitStripCore/Takedown.swift`.

## Where to report

The report screens and the PDF list the official places to report for the country you choose (a best guess from your Mac's region setting until you pick one). They cover the UK (England, Wales and Northern Ireland: Report Fraud, which replaced Action Fraud in December 2025; Scotland: Police Scotland), Ireland, the US, Canada, Australia, New Zealand, France, the Netherlands, Germany, Singapore and India, with general advice for everywhere else. On top of that come the steps that apply anywhere: the platform, the file host, the impersonated company, your bank and your employer. The list is in `Sources/GitStripCore/ReportingContacts.swift`. Please send corrections, with a link to the official page.

## Evidence and PDF reports

Every archive GitStrip checks gets an evidence record, kept for **3 months** by default (30 days to a year in Settings, or until you delete it with **Keep until I delete it**) so you have time to report it. Police, banks and employers can take weeks to ask for evidence; GitStrip notifies you three days before anything is deleted. A record holds:

- What was checked: name, path, size, modification date, and MD5, SHA-1 and SHA-256 hashes (investigators and antivirus vendors match on these). Hashes of every nested archive.
- The archive's file list, as listed by the archive.
- Every finding: location, rule, rating, trigger, indicators, size, SHA-256 and **the full contents as plain text**.
- Indicators of compromise pulled from the findings: URLs, domains, IP addresses, email addresses and browser extension IDs.
- What was stripped and kept, and whether verification passed.
- **Your account**, from the **Report details** form that opens after a detection:
  - who contacted you: the name, role and company they claimed, website, email addresses, phone numbers, profile links, and how they described themselves;
  - where they first contacted you, the job offered, how the file was delivered (direct share, link, repository, cloud drive, during a call) and the link itself;
  - dates of first contact and of receiving the file;
  - whether there was a video call, on which platform, and who appeared on it;
  - whether you ran anything, and any losses;
  - screenshots (video call, chats, their profile, the job advert). Capture part of the screen, add image files, paste, or drag them in. Each is re-encoded as a PNG and hashed.

**Malicious code is never stored as a runnable file.** Records are JSON text (`<id>/record.json`, screenshots in `<id>/attachments/`) in `~/Library/Application Support/GitStrip/Evidence/`, in a folder only you can open (0700), readable only by you (0600), never with an executable bit, and never written out under the original file name. Binary content is stored as the printable strings found in it.

**Encrypted at rest.** Records hold personal details — yours and the scammer's — so record files and screenshots are encrypted with AES-256-GCM. The key is random, made on first use and kept in your login keychain as "GitStrip evidence key"; it never leaves the Mac. Records from older versions are encrypted the first time they are read. Deleting the keychain item makes the records unreadable (they are then purged on the normal schedule). Exported PDFs and JSON are not encrypted: store and send them with care.

**What is stored, and where.** Everything stays on this Mac: evidence records in `Evidence/`, held originals in `Quarantine/`, sandbox copies in `Sandboxes/`, the built-in sandbox's kernel and images in `VM/` (all under `~/Library/Application Support/GitStrip/`), and settings in GitStrip's preferences. GitStrip sends nothing anywhere, except the downloads you ask for (a link you check, the sandbox image, and the built-in sandbox's Linux kernel and init image the first time) and a daily request for the update feed on GitHub (if left switched on in Settings), which carries no information about you (Sparkle's system profile is switched off).

The **PDF report** opens with a cover naming GitStrip, what it does and where to get it, so anyone who receives a report can find the tool. It continues with numbered, colour-coded sections. Every question from the report form is printed with its answer, or "Not answered", as selectable text. The **PDF report** (**Save PDF Report…** in the report form or the Evidence window, or `gitstrip-scan --record-pdf <id> report.pdf`) contains all of the above in one document: the verdict, hashes, nested archives, your account, what happened to the original, indicators of compromise, every finding with its code printed as numbered plain text, the archive listing, and each screenshot on its own page with its caption and hash. Web addresses, email addresses and domains are defanged (`hxxps://evil[.]com`) so nothing in it can be clicked. **JSON…** saves the full record for investigators. The PDF also includes "Getting it taken down" and, if you added it, the results of **Check This Mac**.

If you already ran something from a suspicious project, the **Already ran it?** button lists what to do, in order.

## Build and run

Requires macOS 14+ on Apple silicon and Xcode (or the Swift toolchain). The built-in sandbox's helper is a separate package in `VMHelper/` (Swift 6.2, macOS 26 SDK, Apple's Containerization framework); `build-app.sh` builds it, puts it in `Contents/Helpers` and signs it with `VMHelper/gitstrip-vm.entitlements`, and writes the notices of the open source packages it contains to `Contents/Resources/ThirdPartyNotices.txt`. macOS will not start the helper's virtual-machine network for a program on an external volume, so test the built-in sandbox from a copy of the app on the internal disk (or set `GITSTRIP_VM_HELPER` to such a copy of `gitstrip-vm`).

```sh
Scripts/build-app.sh             # → dist/GitStrip.app, signed with the Developer ID in your keychain (hardened runtime)
Scripts/build-app.sh --adhoc     # ad-hoc signature, runs on this Mac only
open dist/GitStrip.app
```

The bundle identifier is `com.district5.gitstrip`. The command-line scanner ships inside the app: `ln -s /Applications/GitStrip.app/Contents/MacOS/gitstrip-scan /usr/local/bin/`.

You can also drop files on the Dock icon, or use Finder's **Open With → GitStrip**. A folder can be checked too; it is cleaned in place, after a confirmation that lists every change.

Command line:

```sh
swift build
.build/debug/gitstrip-scan TestFixtures/09-nested-archives.zip
.build/debug/gitstrip-scan task.zip --strip-to task-clean.zip --report task.pdf --notes "LinkedIn, 'Acme Crypto', 3 Dec"
.build/debug/gitstrip-scan https://github.com/owner/task --ref feature-x   # check a link without cloning
.build/debug/gitstrip-scan --list-rules      # the rule tables in this README
.build/debug/gitstrip-scan --list-rules-json # the same catalogue as JSON (also in rules.json)
.build/debug/gitstrip-scan --list-records    # evidence records (app and CLI)
.build/debug/gitstrip-scan --record-pdf <id> report.pdf   # the full PDF, including details and screenshots added in the app
.build/debug/gitstrip-scan --check-mac       # read-only check for traces of fake-interview malware
.build/debug/gitstrip-scan --sandbox task-clean.zip [--runtime docker]   # prepare a sandbox and print its start script
```

Exit status: 0 nothing to strip (or verified clean), 1 something found or left, 2 error. Set `GITSTRIP_EVIDENCE_DIR`, `GITSTRIP_QUARANTINE_DIR` and `GITSTRIP_SANDBOX_DIR` to keep records, held files and sandboxes somewhere else, `GITSTRIP_RETENTION_DAYS` to override the retention period, and `GITSTRIP_WATCH_DIR` to make the watcher watch one test folder instead of Downloads. The CLI never moves the file you give it.

Tests: `swift test`. `GITSTRIP_LIVE_SANDBOX=1 swift test --filter testLiveSandbox` also runs real sandboxes with the built-in virtual machine and every installed container tool, using GitStrip's exact commands (`GITSTRIP_LIVE_SANDBOX_ONLY=builtIn` tests one), and checks the user, capabilities, isolation from the Mac, internet on and off, that the web server can be reached from the Mac and that Stop leaves nothing behind (tested with the built-in sandbox on macOS 26 or later, Apple container 1.8, Docker and Podman 6.2). The suite includes a regression test for every bypass above, tests for the holding area, report details and screenshots, a test that strips every fixture and checks the result is clean, and a test that fails if this README is missing any rule in the catalogue.

### Other platforms

The scanner builds on Linux (`swift build --product gitstrip-scan`, with `bsdtar` from `libarchive-tools` and `zip` installed); swift-crypto stands in for CryptoKit and the evidence key lives in `~/.config/gitstrip/evidence.key` (0600). Every fixture strips and verifies clean there too. PDF reports, screenshots, the quarantine flag and the Mac check are macOS-only, and compressed PDF streams are not opened on Linux. The rule catalogue is published as [`rules.json`](rules.json) (regenerated by `Scripts/update-readme-rules.sh`) so scanners for other systems, CI checks and editor extensions can reuse it.

### Releasing

GitStrip lives at [github.com/GitStrip/gitstrip](https://github.com/GitStrip/gitstrip). Each version is a GitHub release with the notarised disk image, its SHA-256, `appcast.xml` (the update feed) and `latest.json` (the feed versions before 2.4.0 read) attached.

```sh
# Bump VERSION and GitStripInfo.version together, commit, then:
git tag v2.3.0 && git push origin v2.3.0
Scripts/release.sh --publish          # NOTES="One line for the update notice" and RELEASE_NOTES=<file> are optional
```

`release.sh` runs the tests, builds and signs the app with the District5 Developer ID (hardened runtime, secure timestamp), notarises and staples the app, makes `dist/GitStrip-<version>.dmg`, signs, notarises and staples that, checks both with Gatekeeper, and writes the SHA-256, `dist/latest.json` and `dist/appcast.xml` (the disk image signed with GitStrip's update key). With `--publish` it creates the GitHub release and uploads all four. Notarisation uses the keychain profile `notary-profile` (set `NOTARY_PROFILE` for another).

- **Download link:** `GitStripInfo.homepage` (`Sources/GitStripCore/Evidence.swift`) is the repository page. Every PDF report prints it on the cover and in the footer, so anyone who receives a report can find GitStrip.
- **Updates (2.4.0 and later):** [Sparkle](https://sparkle-project.org) 2.11 reads `https://github.com/GitStrip/gitstrip/releases/latest/download/appcast.xml` once a day (or on *GitStrip ▸ Check for Updates…*) and asks before installing, unless automatic installs are switched on in Settings. It installs an update only if the disk image is signed with GitStrip's EdDSA update key (public half in `Info.plist` as `SUPublicEDKey`) **and** the app inside is signed with the same Developer ID, so neither a tampered feed nor a swapped download can install anything. The private key is in the release Mac's login keychain under the account `gitstrip` (`generate_keys --account gitstrip`); export a backup with `generate_keys --account gitstrip -x <file>` and keep it somewhere safe, never in this repository: without it, no further update can be delivered to existing copies. GitStrip is not sandboxed, so Sparkle's XPC services are left out of the app. When GitStrip is running from the menu bar only, a found update is announced with a notification rather than a window.
- **Older copies (2.3.0 and earlier):** read `latest.json` (`UpdateCheck.feedURL`) and show a "new version available" link to a page under `https://github.com/GitStrip/` only; `release.sh` keeps publishing it.
- **Reporting and takedown contacts:** run `Scripts/check-contacts.sh` (some government sites refuse automated requests and need checking by hand), review `ReportingContacts.swift` and `Takedown.swift`, and update their `checked` dates. The release script warns when they are more than ten months old.
- The build refuses to run if `VERSION` and `GitStripInfo.version` differ.

New tricks and out-of-date contacts can be reported with the issue templates in `.github/ISSUE_TEMPLATE/`; security flaws in GitStrip itself go through [SECURITY.md](SECURITY.md).

## Test fixtures

`TestFixtures/` holds 17 archives with **fake** malicious content — every hook exits on its first line, domains are `.invalid` and IPs are documentation addresses. See [TestFixtures/README.md](TestFixtures/README.md). Regenerate with `python3 -I Scripts/make_fixtures.py`.

## Limits

GitStrip lowers the risk of a booby-trapped archive; it cannot remove it. It cannot tell whether the project's own code is malicious, and its risk ratings are pattern matches. Read the code before you run it, and run untrusted projects only in the sandbox, a virtual machine or a throwaway account.

## Licence

MIT — see [LICENSE](LICENSE). © 2026 District5 Ltd.
