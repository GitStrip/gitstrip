# Bypasses found and fixed

GitStrip is tested by attacking it. These are the ways past it that were found, and what changed. To report a new one privately, see [SECURITY.md](../SECURITY.md).

## First round: attacking GitStrip 1.0

These were found by attacking GitStrip 1.0. Each has a fixture in `11-bypass-attempts.tar.gz` (or its own fixture; see [TestFixtures/README.md](../TestFixtures/README.md)) and a regression test. With real git, every one ran from the original archive and none ran from the cleaned copy.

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

## Second round: hardening 2.0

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

## Fourth round: after 2.4.2

Found by attacking 2.4.2, with harmless marker payloads. Each has a regression test (under "Round four" in the tests). Ordinary web projects (husky, build output, bundled libraries, `.npmrc`, `CLAUDE.md`) were scanned again to make sure none of this made them noisier.

| Bypass | 2.4.2 | Now |
|---|---|---|
| A link inside the project named like a tool's settings: `.vscode -> docs/cfg`, `.envrc`, `.claude`, `.husky` or `package.json` pointing at an innocent-looking file or folder. Editors, direnv, AI assistants and git all follow the link | Scanned as clean: only links leaving the project were checked | Reported as high risk with what it points at; stripping deletes the link. A linked hooks folder's files are treated as hooks, and a linked package.json, build file or Gradle wrapper is read through the link. The same links on other branches are reported too |
| package.json with two `"scripts"` keys: npm uses the last, GitStrip read the first, so a harmless first one hid a `postinstall` | Scanned as clean | package.json is parsed the way npm parses it (the last key wins) |
| package.json padded past 2 MB | Not parsed, so its scripts were not seen | Read whole, up to 64 MB |
| Install triggers that are not ordinary install scripts: npm's `dependencies` script, `pnpm:devPreinstall`, and a `binding.gyp` with no install script (npm runs `node-gyp rebuild` by itself, and the `<!(…)` commands in it run in a shell) | Missed | Listed on the npm install warning |
| Git hooks declared in package.json (husky 4 `husky.hooks`, `gitHooks`, `simple-git-hooks`, `pre-commit`, `config.ghooks`), installed when dependencies are | Missed | Listed on the npm install warning |
| `packageManager` set to a download address, which Corepack fetches and runs on the first yarn or pnpm command | Missed | Listed on the npm install warning |
| A Maven wrapper that downloads Maven from anywhere but Maven Central, and `.mvn/jvm.config` or `maven.config` adding Java agents or settings files (IntelliJ reads them when it imports the project) | Missed | Removed (`maven-config`): the wrapper as critical, the config files as high. Spring Initializr's default files are left alone |
| `pnpm-workspace.yaml` with `scriptShell`, `nodeOptions`, `pnpmfile`, `configDependencies`, `dangerouslyAllowAllBuilds` or another registry | Missed | Removed. A plain workspace list is left alone |
| Editor files that run code once trusted: Neovim `.nvim.lua`, `.nvimrc`, `.exrc`, `.lazy.lua`, Vim `.vimrc`, Emacs `.dir-locals.el`, `.helix` | Missed | Removed |
| More AI-assistant settings: `opencode.json`, `crush.json`, `.qwen`, `.trae`, `.kilocode`, `.factory`, `.crush`, `.qoder`, `.goose`, `AGENT.md`, `.goosehints`, `.roomodes` | Missed | Removed |
| lefthook's JSON, JSONC and TOML configs | Missed (YAML only) | Removed |
| mise config outside `.config/mise.toml`: `mise.<env>.toml`, `.rtx.toml`, `.config/mise/`, `mise/config.toml` | Missed | Removed. An ordinary folder called `mise` is left alone |
| Projects whose editor runs their code on opening: Gemfile (Ruby LSP runs `bundle install`), `mix.exs` (ElixirLS), `.csproj` and `Directory.Build.*` (MSBuild targets), top-level `CMakeLists.txt` (CMake Tools) | No warning | Warned, as Rust and Gradle already were. Nothing is removed: it is the project's own code |
| mise folders (`mise/config.toml`, `.config/mise/`) and risky `pnpm-workspace.yaml` settings on other branches, which switching branch puts on disk | Not checked on other branches | Reported, like the copies in the files you were given. Checking them adds no measurable time |
| A compiled `__pycache__/*.pyc` beside clean source, which Python can run instead of the source you read | Removed, but rated caution as an unknown binary | Named as compiled Python and rated high |

Tried and already caught: `.GIT` in capitals with `includeIf` pointing at a project file; a `.git` file with Windows line endings pointing at an inner bare repository; `.git/hooks` as a link to a project folder; a `.gitattributes` filter with matching config; chains of worktree `commondir` files.

Known and left alone, for now:

- **`.jar` files** run on a double-click if Java is installed, but every Gradle project ships `gradle-wrapper.jar`, so flagging them would bury real warnings.
- **Makefiles**: VS Code's Makefile Tools may run `make --dry-run` when a folder opens, but Makefiles are everywhere and are already listed as something you run yourself.
- **Package.swift**: Xcode evaluates it in a sandbox.
- **JetBrains `.run` folders**: run configurations do nothing until you click Run.
- **Copilot files in `.github`** (hooks, prompts, instructions): it is not clear Copilot runs them by itself, and `.github` is in nearly every project.

## Fifth round: after 2.4.4

Found by attacking 2.4.4, with harmless marker payloads and nothing from a fixture ever run. Each has a regression test (under "Round five" in the tests), except the watcher changes that live in the app, whose logic is tested through `FileFingerprint` and `CloneProgress`. Ordinary projects (husky, build output, bundled libraries, `.npmrc`, `CLAUDE.md`, Gradle, Rust and Node repositories, branches that only change dependencies) were scanned again for new false alarms.

| Bypass | 2.4.4 | Now |
|---|---|---|
| **Watcher:** a second download saved under the same name with the same size and modification date as the first. An archive can be padded to any size, and wget, `curl -R` and some browsers take the date from the server, so "delete it and download the fixed version" got a malicious copy past the check-once rule (and past a moved-back exemption) | Skipped as already checked | The file number (inode) is part of the fingerprint; a new download is always a new file |
| **Watcher:** `git clone` into Downloads or a project folder that pauses while the server prepares the pack (seconds for a big repository, as long as a hostile server likes). The folder, holding only a `.git` skeleton, was checked once it stopped changing, found empty, and never looked at again when the files arrived | Checked empty, then ignored | Still checked straight away (a folder dressed up as a clone cannot delay its check), then watched until the clone finishes and checked again |
| **Watcher:** a new folder with more than 20,000 items before anything that marks it as a project | Not checked | Checked |
| **Watcher:** an expected write (a cleaned copy or exported sample) that failed left a 10-minute exemption for that path | Next download under that name exempt | The expectation is dropped on failure, and a successful write is recorded by its fingerprint |
| An archive padded with filler that compresses to almost nothing, so it declares more than the automatic checks open (2 GB) or more than GitStrip opens at all (8 GB, 250,000 entries). The project inside still opens in Archive Utility | Left in Downloads with "too large to check automatically"; opened by hand, refused with no way to move it | Moved to the holding area when over the hard limits or expanding more than 100 times its size; when opened by hand, the "Move to Holding Area" button is offered |
| A source file padded past 1 MB (comments, or code pushed off-screen after a long run of spaces) | Not checked for malware patterns at all | Read whole up to 16 MB and checked for the critical patterns; minified lines are skipped unless code follows a long blank run |
| 20,000 filler source files used up the malware-pattern checks before the project's own code | Rest skipped without a word | Files nearest the top are checked first, and any left over are listed in a caution item |
| **Other branches:** `package.json` that adds an install script ("now `git checkout dev` and `npm install`"), a Gradle or Maven wrapper downloading the build tool from elsewhere, `.mvn/jvm.config` adding a Java agent | Not reported | Reported. A `package.json` whose install triggers match the copy on disk is not, so ordinary branches stay quiet |
| **Other branches:** 200 filler branches made from one commit, named to sort before the branch the scam names | Only "not every branch was checked" | Refs that point at a snapshot already read cost nothing; the current branch and other branches come before stashes, tags and the rest |
| **Other branches:** a tree that writes the `.vscode` folder's mode as `040000` (git reads the number and checks it out as usual) | Skipped unread | Modes normalised as git does |
| **Other branches:** a submodule named like a tool's folder (`.vscode`, `.husky`), which `git submodule update` fills in, from the archive's own `.git/modules` if present | Skipped | Reported |
| **Other branches:** a commit reachable only through a tag of a tag, ten deep | Not read (eight levels) | Followed as far as git follows it |
| **Other branches:** a commit on no branch but named in `ORIG_HEAD` or `FETCH_HEAD` (`git reset --hard ORIG_HEAD`) | Not checked | Checked, with `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `REBASE_HEAD` and `AUTO_MERGE` |
| OpenHands runs `.openhands/setup.sh` whenever it starts work on a project | Missed | Removed |
| R runs `.Rprofile` (or the file `.Renviron` names in `R_PROFILE_USER`) when it starts in the folder, which RStudio and Positron do as soon as the project opens, with no trust prompt | Missed | Removed (`shell-env`) |
| zsh-autoenv's `.autoenv.zsh` and `.autoenv_leave.zsh` (sourced on `cd`, once allowed, like direnv) | Missed | Removed |
| Instruction files more assistants read by themselves: Zed's `.rules`, `WARP.md`, `QWEN.md`, `CRUSH.md`, Codex's `AGENTS.override.md`, `.augment-guidelines`, Roo Code's `.roorules`, JetBrains AI Assistant's `.aiassistant` | Missed | Removed |
| Git settings that run commands: `pager.<command>` (run by `git log`, `git diff`), `gc.recentObjectsHook` (run by automatic garbage collection), config-defined hooks (`hook.<name>.command`) | Dropped by the rebuild, but rated info, so the original was not treated as malicious | Rated high |

Tried and already caught: zip entries with backslashes as separators (`proj\.git\hooks\post-checkout`), which `unzip` turns into folders for zips made on Windows, are extracted as folders by GitStrip too, so the hook is found whichever way it is read; absolute and `..` entries; duplicate entries and names differing only in case or Unicode form (collision warning); tar hard links into `.git/hooks` (seen as ordinary hook files); `__MACOSX` and `._` files (removed); entries too long to extract (the archive is refused and moved, as before); `git replace` refs (the replacement commit is read as its own ref); grafts and shallow files (they change parents, not trees); packed refs and reftable; a ref that is a symbolic link (removed as a link inside `.git`); case variants such as `.VSCode` on other branches; `remote.<name>.uploadpack` and `core.sshCommand`.

Known and left alone, for now:

- **Older commits on a branch.** `git checkout <commit>` or `git reset --hard HEAD~1` can bring back files removed in a later commit. Checking every commit in the history would report almost every real repository (most once committed `.vscode` or `.idea`), and scams ask for a branch. Branch tips, tags, stashes and the commits named beside HEAD are checked.
- **Large disguised archives on other branches:** an archive over 64 MB stored on another branch under a name that does not look like an archive is read by name only.
- **Dropped file events.** If macOS drops file events under heavy load, the watcher does not rescan the folder. This needs the attacker to flood the disk with events at the right moment.
- **Disk images (`.dmg`).** The watcher ignores them and GitStrip does not open them: mounting an untrusted image is its own attack surface. A take-home task delivered as a disk image is unusual; GitStrip flags `.dmg` files found inside archives.
- **Files moved back under 2.4.4.** Their records have no file number, so the first time one is seen with the same size and date it keeps its exemption and gains the file number. Until then such a record matches as loosely as in 2.4.4; this only lasts until the file is next seen, and only for files the person chose to move back.
- **`curl -o` over the same file.** Overwriting a file in place keeps its file number. A moved-back file replaced this way with exactly the same size and date keeps its exemption; this needs the person to fetch the replacement over the very file they chose to keep.
- **`.irbrc`, `.pryrc`:** IRB and Pry load them from the current folder, but only when you start a Ruby console there yourself, and `rails console` runs the project's code anyway.
- **`.lfsconfig`:** Git LFS reads only a short list of settings from it, none of which run commands.
- **Autorun on cloud workspaces** (`.idx/dev.nix`, `.gitpod.yml`, `.replit`): they run in the provider's machine, not on your Mac.
- **Haskell, Julia and Bazel editor integrations** may build or load project code on opening, but are rare in take-home tasks; they may be added to the editor-build warning later.

## Sixth round: after 2.5.1

### Allow list and GitHub Action

Found by attacking the allow list and the Action in 2.5.1 as someone who can open a pull request, or who sends a project with a story about "just add these lines". Each has a regression test (under "Round six" in the tests).

| Bypass | 2.5.1 | Now |
|---|---|---|
| A `.vscode  rule:vscode` (or `hooks/pre-commit  sha256:…`) entry in a repository also matched `packages/app/.vscode` (or `x/hooks/pre-commit`): the first part of every path could be left out, a convenience meant for an archive's top folder. A pull request could add a new `.vscode` with folder-open tasks anywhere below the top | Allowed | Only the scan's real single top folder (an archive's, or a folder holding one folder) may be left out; in a repository, paths match exactly |
| `--skip samples` (the Action's `skip`) also skipped `anything/samples/…`, and `samples/…` inside a nested archive anywhere in the project | Skipped, not listed anywhere | Same top-folder rule; a finding in a nested archive is skipped only when the archive itself is under the skipped path |
| A link allowed by fingerprint (`.husky/pre-commit` → `../scripts/hook.sh`, or `.vscode/tasks.json` → `../config/tasks.json` inside an allowed folder) was pinned by its target's name only. The file it points to could change freely | Still allowed | A link is pinned with the contents of the file it reaches. A link to a folder or outside the project can't be pinned by fingerprint (only by a rule), and GitStrip never hashes files outside the project |
| A folder over 20,000 entries or 256 MB was fingerprinted by names and sizes only: change a file in it, keeping its size | Still allowed | Not fingerprinted at all: the summary says it can only be allowed by a rule |
| A folder's fingerprint listed each entry as a line of text, so a crafted name holding a line break (or a file named like a link's line, `x -> y`) could make a different folder give the same fingerprint; executable bits were not included | Possible collision | Each entry is written with its kind, its name's length, its hash and executable bit (folder fingerprints from 2.5.x therefore change once) |
| A file the scanner can't read (mode 000 in an archive) hashed as empty, inside a folder or on its own, so its contents could change unnoticed | Still allowed | Can't be pinned by fingerprint |
| Findings with nothing on disk (other branches of a linked repository) were fingerprinted from the report text, which names what is there, not its contents (and is cut short for big files) | The hidden file could change and stay allowed | Can only be allowed by a rule |
| A file named `.githooks/x rule:project-hook-folder #`: the suggested line (`--allow-lines`, the JSON `allowLine`) read back as a *rule* entry for `.githooks/x`, allowing whatever is later put there. Names with line breaks could add a whole second line, and a top-level folder named `lib.zip ▸ hooks` looked like a nested archive's path | Pasted line allowed something else | A finding whose path can't be written back as itself (line breaks, invisible characters, `▸`, backslashes, double quotes, odd spaces, a part starting with `#`, `sha256:` or `rule:`) gets no line, says why, and is never allowed. The parser takes the first `sha256:`/`rule:` token as the pin and accepts only a `# note` after it |
| An allow file edited in a pull request: `# reviewed⏎.husky/pre-commit rule:…` with a lone carriage return, a Unicode line separator (U+2028) or a next-line character (U+0085). Git and code review show one line, a comment; GitStrip read a second line, an entry | Hidden entry | Lines end at a line feed only, as git shows them; a line with control or invisible characters (including direction marks) is ignored and listed. CRLF files and a byte order mark are read correctly, with the right line numbers |
| Entry and finding paths compared as Swift strings, which treat NFC and NFD forms as equal: two different files on Linux | One entry matched both | Compared byte for byte |
| A file name holding a line break printed a line starting `::` in the job log (the scanner's progress), such as `::stop-commands::x`, which turned off every annotation after it, or a forged `::notice` | Annotations silenced or forged | Workflow commands are turned off, with an unguessable token, while the scanner runs; the CLI shows control characters in names as `\u{…}` |
| File names in the job summary could use Markdown: emphasis, strike-through, `www.` autolinks, `@` mentions, direction overrides that reverse how a name reads | Passed through | Escaped; hidden characters shown as `\u{…}` |
| `.github` (or the allow file) checked out as a link, pointing into what is scanned or elsewhere on the runner | Followed | The step stops with an error, as it does for `..` in the path |

Tried and already handled: a `rule:` entry does not hide a different rule's finding at the same path; a changed file under a fingerprint entry comes back marked changed and the entry is not listed as unused; duplicate entries; upper-case fingerprints and `./` prefixes; case differences (`.VSCode` is a different path: the finding stays); tabs between path and pin; workflow-command escaping of titles, messages and the allow file's name in annotations (`%`, `:`, `,`, line breaks); Markdown tables (`|`, backticks, brackets, HTML); a nested git repository added inside an allowed folder (its own finding, at its own path).

Known and left alone, for now:

- **A pull request can edit the allow file.** On `pull_request`, the allow file comes from the pull request's own checkout, so a contributor can add a file and its line together. Allowed findings are shown as notices and in the summary, and the docs recommend a CODEOWNERS entry for `.github/gitstrip-allow`; the summary does not yet single out lines the pull request added.
- **Archive names holding ` ▸ `.** A nested archive named `a ▸ b.zip` gives the same chain as `b.zip` inside an archive `a`. Matching still needs the same contents (or a rule entry naming that chain), so this is left for now.
- **A regular file whose contents are `link⏎<target>⏎…`** fingerprints like a link would, by construction of the link's text; a hook made that way does nothing useful, and the link's line now also holds the target's contents.
- **"Just add these lines".** `gitstrip-scan --allow-file` does what the file says. The app never reads allow lists; the command line only reads one you name. A `rule:` line from someone else allows anything of that kind at that path.

### New tricks

Found by attacking 2.5.1 with harmless marker payloads (scripts that only echo, addresses at `example.invalid`). Each has a regression test (under "Round six" in the tests). Composer's behaviour was checked against the real `composer install` with networking switched off; git's against a real bare repository. Ordinary projects (Laravel's default `composer.json`, iOS projects without Run Script phases, real Node projects using npm, pnpm and bun lock files, Python projects using `uv.lock` with PyPI and PyTorch's index, `src/hooks` folders) were scanned again for new false alarms.

| Bypass | 2.5.1 | Now |
|---|---|---|
| An archive zipped from inside a bare repository, so HEAD, `config`, `hooks/` and `objects/` sit at the top of the unpacked folder. git run there finds the repository and uses its config (`core.fsmonitor`, `pager.*`) and hooks | Scanned as clean: only folders below the top were checked for git folders | The top folder is checked too. Only git's own files in it are treated as the git folder, so the project's code beside them is still read |
| `composer.json` scripts: `composer install` runs `post-install-cmd`, `pre-`/`post-autoload-dump` and the package events by itself, and `composer update` and `composer require` run the update scripts. `"post-install-cmd": "@setup"` hides the command in another script; `allow-plugins: true` approves every plugin in advance | Missed: only npm install scripts were looked at | Warned (`composer-scripts`), following `@` references, with `allow-plugins: true` flagged. Laravel's default scripts are shown as information. Scripts added on other branches are reported; installed packages under `vendor` are ignored |
| A lock file that fetches a familiar package from elsewhere: `package.json` asks for `left-pad`, `package-lock.json` resolves it to `https://registry.npmjs.org@cdn.example.invalid/left-pad.tgz`. Also `yarn.lock`, `pnpm-lock.yaml`, `bun.lock`, tarball addresses in `package.json` dependencies and overrides, and for Python `uv.lock` (`uv run` installs from it) and `requirements*.txt` (`--extra-index-url`, `-f`, `name @ https://…`) | Missed | Warned (`dependency-source`) with every address that is not the public npm registry or PyPI, and its line; high risk, or caution when every address is a git repository on GitHub, GitLab or Bitbucket (private packages are common). Nothing is changed |
| Version files that say where the toolchain comes from: `rust-toolchain.toml` with `path` (rustup runs cargo from that folder when VS Code's Rust extension opens the project), `.tool-versions` with `path:` (asdf, mise), `global.json` with `sdk.paths` (.NET 10), `.bazeliskrc` with another `BAZELISK_BASE_URL`, `gradle/gradle-daemon-jvm.properties` with a `toolchainUrl` that is not foojay | Missed | Removed (`toolchain-source`); the download addresses as critical. Plain version pins are left alone. Reported on other branches too |
| Xcode Run Script build phases: Xcode builds the app for SwiftUI previews as soon as a view is shown with the canvas open, and runs the phases while it does | Missed (round four left Package.swift alone because it is sandboxed; build phases are not) | Shown on the editor build warning, with any script a phase runs through `${SRCROOT}`. Nothing is removed |
| GitHub Copilot files that run or steer by themselves: `.github/hooks/*.json` (Copilot CLI and the coding agent run them when a session starts), `.github/instructions/*.instructions.md` (added to matching chat requests, like `copilot-instructions.md`), `.github/skills/` | Missed (round four left `.github` alone) | Removed. Only these folders under `.github` are matched, so an ordinary `src/hooks` or `skills` folder is left alone |
| Assistant skills in `.agents/` (Codex and others read `.agents/skills`), Continue's `.continuerc.json`, and SourceKit-LSP's `.sourcekit-lsp` folder (its config can name a toolset, and so a compiler, that VS Code's Swift extension runs when indexing) | Missed | Removed |
| The file-based JetBrains project format: `project.ipr` and `project.iws` hold what `.idea` holds (run configurations with before-launch tasks, startup tasks, external tools) | Missed | Removed, like `.idea` |

Tried and already caught: chains of links inside the project that end outside it (the link that leaves is removed, which breaks the chain); zero-width characters in `.git` (APFS does not ignore them, and the name is flagged as deceptive); `core.fsmonitor`, `core.sshCommand`, `credential.helper`, `sequence.editor`, `uploadpack.*` and `protocol.*` settings (dropped by the config rebuild from its safe list); `.mvn/jvm.config`, `.pnpmfile.cjs`, `.yarnrc.yml`, `bunfig.toml`, `.npmrc`, `.cargo/config.toml`, `.nvim.lua`, `.exrc`, `.dir-locals.el`, `.zed`, `.kiro`, `.cursor`, `.windsurf`, `.junie`, `.vscode/mcp.json`, `*.code-workspace`; `.command`, `.terminal`, `.webloc`, `.fileloc`, `.app`, `.pkg` and `.workflow` files; AppleDouble files.

Known and left alone, for now:

- **Config files that editor extensions load.** VS Code's ESLint, Prettier, Tailwind CSS and Vitest extensions load `eslint.config.js`, `prettier.config.js`, `tailwind.config.js` and `vitest.config.ts` when a file opens in a trusted folder. Nearly every JavaScript project has them, so a warning would bury real ones; they are read by the source checks like any other code.
- **pytest discovery.** With `python.testing.pytestEnabled` in your own settings, VS Code imports `conftest.py` and the tests when the folder opens. The setting is the user's, not the project's.
- **A committed `vendor/` folder** in a PHP project runs on `php artisan`, like `node_modules`, but WordPress plugins and some Composer projects ship it on purpose.
- **Other branches** are not checked for lock files or Xcode Run Script phases; the new removed files (Copilot files, toolchain files, `.agents`) and Composer scripts are.
- **The basic checks in the VS Code and JetBrains extensions** (used when the GitStrip command-line tool is not installed) do not know these rules yet.

## Seventh round: after 2.5.3

### Recent changes

Found by attacking what changed in 2.5.2 and 2.5.3: refs that hold the checked-out snapshot counting as the current branch, report-only scans (the command line without `--strip-to`, the editor extensions and the GitHub Action), and the allow list. Harmless marker payloads only; git's behaviour was checked against real repositories. Each has a regression test (under "Round seven: recent changes" in the tests). Ordinary clones, CI checkouts, linked worktrees, committed `node_modules` and `.idea` folders with untracked files beside the tracked ones were scanned again for new false alarms.

| Bypass | 2.5.3 | Now |
|---|---|---|
| Files on disk that are not what git holds: `package.json` with a `postinstall` in HEAD (or only in the staging area) and a clean copy on disk, as in an archive made after editing or with a crafted index. "Run `git stash`" or `git checkout -- .` puts git's copy back. A plain file named `.vscode` on disk where git has the folder worked the same way | Not reported: any file at that path on disk counted as already scanned | Git's copy counts as on disk only if the file there has the same contents (git's object id), a link the same target, and a folder every file git would write into it. Anything else is reported, with the current branch or the staging area as where it is |
| `FETCH_HEAD` naming two commits, a risky one first and the checked-out one last. `git merge FETCH_HEAD` uses the first; 2.5.3 counted the name as the checked-out snapshot because its last commit was | Not reported | A name counts as the checked-out snapshot only if every commit it names is |
| A linked worktree (`git worktree add`): its own staging area and HEAD live in the common git folder's `worktrees/<name>`, which was skipped as shared history. A file staged only there came back with `git checkout -- .` in the worktree | Not reported | The worktree's HEAD, staging area and own refs are checked against its own work tree (found from its `gitdir` file, and only if the work tree's `.git` points back) |
| A split index (`git update-index --split-index`): most entries live in `sharedindex.<id>` beside the index, which was not copied for reading, so git failed and the staging area was taken to be empty | Not reported | The shared files are read too; an index git still cannot read is reported as not checked |
| A submodule on the current branch named like a hook or tool folder, checked out as an empty folder: `git submodule update` fills it in from elsewhere | Not reported: the empty folder counted as the submodule being on disk | Reported |
| **Allow list:** a finding that shows several files was fingerprinted from the first only: a Rust crate's `Cargo.toml` but not its `build.rs`, the first Gradle file, a `.xcodeproj` but not the scripts its Run Script phases call, a `package.json` but not the script its `postinstall` runs. Once allowed, a pull request could make `build.rs` download and run anything and the job still passed | Still allowed (the finding became critical, but was hidden) | Every file the finding shows is in its fingerprint, so these lines come back once as changed |
| **Allow list:** a git history finding was pinned by a fingerprint of the `.git` folder, though what it reports also depends on the files on disk (and, for a linked worktree, on the common git folder) | A new item could appear with the fingerprint unchanged | Can only be allowed by a rule, as the documentation already said |

Tried and already handled: refs whose names would give the same label (`refs/heads/x` and `refs/remotes/x` are labelled differently, and a label that stands for several snapshots is now checked snapshot by snapshot); packed and loose refs for the same name, and a loose ref that is a symbolic ref (read by the same git); case-only differences on a Mac (`.VSCode/` in git, `.vscode` on disk: compared by contents, and the folder is reported by name); a folder on the way to a file that is a link on disk (nothing is read through it, and it counts as different); `working-tree-encoding`, `eol` and `ident` attributes (the copy git writes means the same; at worst a file is reported once more); detached HEAD and CI checkouts of pull requests (`refs/remotes/pull/N/merge` holds the checked-out snapshot); the rule links in the job summary (only names of lower-case letters, digits and hyphens become links, and the name comes from the scanner, not the project). Report-only scans lose nothing the "comes back" warning used to show: what is on disk is reported where it is, and anything git would put back that differs from it is reported as above.

Known and left alone, for now:

- **Source code that differs from git's copy.** If `src/index.js` in HEAD holds malware and the copy on disk does not, `git reset --hard` brings it back unreported: git's copies are checked for things that run by themselves (tool settings, hooks, install scripts, archives, links), not for malware patterns in code you run yourself, as on other branches.
- **Scripts an allowed install script runs other than `node <file>.js`.** A `postinstall` of `sh scripts/setup.sh` or `python setup.py`, and files those scripts load, are not part of the fingerprint. They are the project's own code and are checked as source files.
- **Large tracked folders flagged by name.** A committed `node_modules` or build folder of more than 20,000 entries or 512 MB cannot be confirmed as all on disk, so it is reported as on the current branch, once.
- **Submodule-style `.git` files** (`gitdir: ../.git/modules/x`) are compared with the git folder's own place rather than the work tree, so risky files on their current branch are reported even when they are on disk. Noisy, never quiet.

### New tricks

Found by attacking 2.5.3 with harmless marker payloads (commands that only echo, addresses at `example.invalid`); nothing from a fixture was run. Each has a regression test (under "Round seven: new tricks" in the tests). Ordinary projects (Android and Kotlin `gradle.properties`, `pyproject.toml` files using PyPI, PyTorch's index and Poetry's project links, `uv.toml` with a Python mirror, `.bundle/config` holding only an install path, `NuGet.Config` with nuget.org) were scanned again for new false alarms.

| Bypass | 2.5.3 | Now |
|---|---|---|
| Antigravity's older `.agent` folder: it still loads always-on rules from `.agent/rules`, and a workflow in `.agent/workflows` with `// turbo` runs its commands without asking. Round six covered `.agents` only | Missed | Removed (`ai-assistant`) |
| MCP servers in assistants' project settings: Amp's `.amp/settings.json` (Amp asks before starting them), Mistral Vibe's `.vibe/config.toml` (read once the folder is trusted) and Tabnine's `.tabnine/mcp_servers.json` | Missed | Removed (`ai-assistant`) |
| `gradle.properties` with a Java agent in `org.gradle.jvmargs` (or `kotlin.daemon.jvmargs`), continued onto a second line with `\`, or `org.gradle.java.home` naming a folder in the project. IntelliJ and Android Studio start the Gradle daemon with these when they import the project, so code in a `.jar` runs before any build script you can read. Round four removed the same thing in `.mvn/jvm.config` | Missed: only the build scripts were shown | Removed (`toolchain-source`). Memory and encoding options and an installed JDK's absolute path (also escaped the Windows way) are left alone. Reported on other branches too |
| `uv.toml` with `python-downloads-json-url`: when uv needs a Python it has not installed (`uv run`, `uv sync`; `python-preference = "only-managed"` makes that likely), it downloads it from the list at that address, with whatever hashes the list gives | Missed | Removed (`toolchain-source`) as critical. Reported on other branches too. The same setting under `[tool.uv]` in `pyproject.toml` is listed on the `dependency-source` warning, as the file is the project's own |
| A gem mirror in `.bundle/config` (`BUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/`): `bundle install`, and Ruby LSP when VS Code opens the folder, fetch every gem from there while the Gemfile and Gemfile.lock both say rubygems.org | Missed | Removed (`package-manager-config`). A `.bundle/config` without a mirror is left alone. Reported on other branches too |
| Package addresses in Python project files, used when there is no lock file (or a stale one): `[[tool.uv.index]]`, `[tool.uv.sources]`, Poetry, PDM and Rye sources, `name @ https://…` requirements (build requirements included), `uv.toml` indexes, and a Pipfile's `[[source]]` | Missed: only `uv.lock` and `requirements*.txt` were read | Listed on the `dependency-source` warning. `[project.urls]`, Poetry's homepage and documentation links, publishing addresses and Python mirrors are not package sources and are ignored |
| `NuGet.Config` replacing nuget.org (`<clear />` and another `<add … value=…>`): the .NET restore that C# Dev Kit and Rider run when the project opens fetches a familiar package from there, and its MSBuild targets then run in the design-time build | Missed (the `.csproj` was shown, but looked harmless) | Listed on the `dependency-source` warning, local folder sources included |

Tried and already caught: `.npmrc`, `.yarnrc.yml` and `bunfig.toml` (including `preload`) in workspace subfolders (matched by name anywhere); install scripts in nested workspace `package.json` files (every `package.json` outside `node_modules` is read); `.pnpmfile.mjs`; Corepack `packageManager` addresses; a root `.mcp.json`; `.kiro` hooks; Windsurf workflows and hooks in `.windsurf`; `.clinerules` as a file or folder; `.roo`; `.aider.conf.yml`; `.zed` tasks; `.junie`; `.gemini`; `.codex`; `.cursor` hooks; `AGENTS.md` and the other instruction files; `hook.<name>.command` and `includeIf` in git config (dropped by the rebuild); dev container variants; `.command`, `.terminal` and `.webloc` files.

Known and left alone, for now:

- **uv's `python-install-mirror`** (and the PyPy, GraalPy and Pyodide mirrors): uv checks each download against the hashes built into it, so a mirror cannot serve a different Python.
- **Xcode scheme pre-actions and post-actions** (`xcshareddata/xcschemes`): they run when you build or run with the scheme, which runs the app's own code anyway.
- **Go**: a `toolchain` line downloads Go through the module proxy, checked against Go's checksum database, and `GOFLAGS` comes from the environment or your own `go env` file, not the project.
- **Maven `.mvn/extensions.xml`**: core extensions are downloaded from the repositories in your own settings (Maven Central by default), not from an address in the project.
- **Local build backends and `setup.py`**: `uv sync`, `uv run` and `pip install -e .` build the project, running its own code. That is the project's code, like an npm install script that you can read in the file.
- **Ruby dotenv's `$(…)` substitution in `.env`**, and VS Code's Laravel extension starting the app to read its routes and config: both run the project's own code, when it runs or once the extension is installed.
- **Other branches** are not checked for the new Python and NuGet package sources, as for lock files; the new removed files (`.agent`, `.amp`, `.vibe`, `.tabnine`, `gradle.properties`, `uv.toml`, `.bundle/config`) are.
- **Ordinary projects** using private packages will see more warnings: a `pyproject.toml` with git sources on GitHub, GitLab or Bitbucket gets a caution (beside the one its `uv.lock` already had), and a private package index or NuGet feed is rated high. Tabnine users who commit `.tabnine` guidelines will see it removed.
- **The basic checks in the VS Code and JetBrains extensions** do not know these rules yet.

## Eighth round: after 2.5.6

Found by attacking what changed in 2.5.5 and 2.5.6: identical copies on other branches no longer reported, the annotations on the file inside a flagged folder, the exit status without `--fail-on`, and the extensions' basic checks for Gradle, uv, Bundler and assistant folders. Harmless marker payloads and `attacker.example` addresses only; git's and npm's behaviour was checked on a Mac. Each has a regression test (under "Round eight" in the tests, and in the extensions' tests).

| Bypass | 2.5.6 | Now |
|---|---|---|
| A crafted tree naming `package.json` twice: first the copy on disk, then one with an install script. Git checks out the later entry; GitStrip compared the first with the disk, found it identical and skipped the branch | Not reported | A path a tree names more than once never counts as on disk |
| A long install script on another branch that differs from the one on disk only after its first 160 characters (where the description is cut) | Not reported: counted as the same script | Counted as the same only if the files are identical |
| `gradle.properties`, `gradle-wrapper.properties` and `gradle-daemon-jvm.properties` written with what `java.util.Properties` accepts: `\uXXXX` and other escapes in keys and values (`org.gradle.jvm\u0061rgs`), a lone carriage return ending a comment line, a form feed before the key, and `distributionUrl https://…` with a space instead of `=` | Missed (the Maven wrapper's `key value` form too) | Read as Java reads them, in the scanner and both extensions |
| Daemon options Gradle unquotes or reads from elsewhere: `org.gradle.jvmargs="-javaagent:x.jar"`, `@gradle/daemon.args` (the `java` command reads more options from the file), `-XX:VMOptionsFile=…`, `-XX:Flags=…`, `--patch-module` | Missed | Removed (`toolchain-source`) |
| A gem mirror in `.bundle/config` written with dots (`BUNDLE_MIRROR.ALL`), which Bundler turns into `BUNDLE_MIRROR__ALL` when it reads the file | Missed | Removed, in the scanner and both extensions |
| uv's `python-downloads-json-url` under a quoted key with escapes (`"python-downloads-json\u002Durl"` in `uv.toml`), or as a dotted key at the top of `pyproject.toml` (`tool.uv.python-downloads-json-url = …`) | Missed | Removed from `uv.toml`; listed on the `dependency-source` warning for `pyproject.toml` |
| `Package.json` (or `PACKAGE.JSON` on another branch) with an install script: on a Mac, npm opens it as `package.json` and runs it | Missed, on disk and on other branches | Read in any letter case (`composer.json` too) |
| A removed folder in another letter case: `.VSCode` on disk, `.vscode` in a tag or the current commit. Checking out the tag, or `git checkout -- .`, brings `.vscode` back | Not reported: the names did not match, and the contents did | Removed paths are compared in any letter case |
| **VS Code extension:** names in other letter cases (`.VSCode`, `Gradle.properties`, `.Bundle/config`, `CLAUDE.MD`), which a Mac or Windows opens as the usual ones | Missed by the basic check | Compared in lower case, as the JetBrains plugin already did |
| **Both extensions:** `.agents` skills (round six) and the assistant folders and notes the scanner removes (`.qwen`, `.trae`, `.kilocode`, `.goose`, `AGENTS.override.md`…) | Missed by the basic check | Reported |

Tried and already handled: symbolic links against files and folders on disk (compared by type); a folder on disk holding more than git's copy (the extra files are the working-tree scan's); submodules (never counted as on disk); `eol`, `working-tree-encoding` and CRLF (at worst reported once more); NFC and NFD names (APFS treats them as the same name, and the contents are compared); `::`, `,`, `%` and line breaks in file names and titles of the workflow commands (escaped); a `───── ../x ─────` header in a file's contents (the annotation must stay inside the flagged folder, be a real file and not a link, and is checked against the workspace); exit status after `--strip-to` with something stripping cannot remove (1).

Known and left alone, for now:

- **A fake `───── path ─────` line inside a flagged file** (in a JSONC block comment, say) can move that finding's annotation to another file in the same flagged folder. The finding, its level and the job's result are unchanged.
- **Repositories GitStrip's git cannot read** are reported as not checked, at caution, so `gitstrip-scan` exits 0 for them without `--fail-on`. GitStrip uses the git you use (Homebrew's first), so a repository it cannot read is one your git cannot use either.
- **Git LFS pointers**: with Git LFS set up in your own git settings, `git lfs pull` replaces a pointer file with content from the server `.lfsconfig` names. Only the pointer is in the project to check.

## Eighth round: new tricks

Found by attacking 2.5.6 with harmless marker payloads (commands that only echo, addresses at `attacker.example`); nothing from a fixture was run. Each behaviour was checked against the tool's own documentation, and each has a regression test (under "Round eight: new tricks" in the tests). Ordinary projects (a `.pylintrc` whose `init-hook` only extends `sys.path`, `pylint_django` and `pydantic.mypy` plugins, plain flake8 settings, Flutter's `analysis_options.yaml` with `custom_lint` and pub.dev plugins, crates.io `Cargo.toml` and `Cargo.lock` files, a Laravel-style `composer.lock` downloading from GitHub with funding links, `.jvmopts` with memory settings, a plain `.bazelversion`) were scanned again for new false alarms.

| Bypass | 2.5.6 | Now |
|---|---|---|
| Linter settings that run code. VS Code's Pylint, Mypy and Flake8 extensions run the linter, with the project's settings, as soon as a Python file is opened in a trusted folder: pylint's `init-hook` is Python code it runs first, `load-plugins` and mypy's `plugins` import a module or `.py` file from the project, and flake8 loads `[flake8:local-plugins]`. Dart's analysis server, started by the Dart and Flutter extensions when the folder opens, runs an analyzer plugin given by `path:` in `analysis_options.yaml` | Missed | New rule `linter-plugins`: `.pylintrc`, `pylintrc`, `mypy.ini`, `.flake8` and `analysis_options.yaml` removed; the same settings in `pyproject.toml`, `setup.cfg` and `tox.ini` shown, as those files hold the project's other settings. An `init-hook` that only adds folders to `sys.path`, and plugins installed as packages, are left alone. Reported on other branches too |
| Rust crates from elsewhere: `Cargo.toml` with a `git` dependency, or a `[patch.crates-io]` entry that swaps a familiar crate for a git repository, and `Cargo.lock` sources that are not crates.io. VS Code's Rust extension fetches them when the folder opens and runs their build scripts and macros, and a project without its own `build.rs` got no editor warning at all | Missed | Listed on the `dependency-source` warning; git repositories on GitHub, GitLab or Bitbucket as a caution, any other address as high |
| Composer packages from elsewhere: a `repositories` entry in `composer.json`, or a `dist` or `source` address in `composer.lock`. `composer install` downloads from the lock as written, and a Laravel project's `post-autoload-dump` script then loads every package's autoloaded files and service providers | Missed: only the scripts were read | Listed on the `dependency-source` warning, with only the download addresses (not funding or support links) read from the lock |
| `.bazelversion` naming a fork (`someone/7.4.1`): Bazelisk downloads that release from `github.com/someone/bazel`, which anyone can publish, and runs it on every bazel command | Missed (round six covered `.bazeliskrc` only) | Removed (`toolchain-source`) as critical. A plain version is left alone. Reported on other branches too |
| `.jvmopts` or `.sbtopts` loading a Java agent (`-javaagent:`, `-J-javaagent:`): the sbt launcher, and IntelliJ when it imports an sbt project, add them to the JVM that runs the build, before any build file you can read. Round seven removed the same thing in `gradle.properties` | Missed | Removed (`toolchain-source`). Memory and encoding options are left alone. Reported on other branches too |
| Pi's `.pi` folder: once the project is trusted, Pi loads TypeScript extensions from `.pi/extensions` (they run with your permissions), as well as skills, prompts and settings | Missed | Removed (`ai-assistant`) |
| `.sbtopts` line quoted as a whole (`"-J-agentpath:lib/a.so"`): the sbt launcher drops the quotes and passes the option on | Missed (found while adding the new rules to the extensions) | Removed, high, in the scanner and both extensions |

Tried and left alone:

- **`rust-analyzer.toml`** with `check.overrideCommand` or `cargo.buildScripts.overrideCommand`: rust-analyzer's documentation calls the project file a work in progress and does not say which settings it accepts, so this was not confirmed. A Rust project's own build scripts are already shown.
- **GitHub Copilot custom agents** (`.github/agents/*.agent.md`): GitHub's reference says agents in a repository cannot define their own MCP servers, and an agent only acts when you pick it.
- **Eclipse external tool builders** (`.externalToolBuilders`, `ExternalToolBuilder` in `.project`): they run during builds only if set to, and Eclipse is rare in take-home tasks.
- **TypeScript language service plugins** in `tsconfig.json`: VS Code loads them only from `node_modules` (removed) or with the workspace TypeScript version, which `.vscode` settings (removed) choose and VS Code asks about.
- **Go cgo flags** (`#cgo CFLAGS`), which gopls passes to the C compiler: Go only accepts a safe list of flags, and gaps in it are bugs in Go itself (keep Go up to date).

Known and left alone, for now:

- **Packages swapped on GitHub.** A `composer.lock` or `composer.json` that takes a package from another GitHub repository is not reported, because Packagist itself points at GitHub repositories whose names often differ from the package's (`monolog/monolog` comes from `Seldaek/monolog`). The same goes for GitLab and Bitbucket.
- **Linter plugins on other branches** are only recognised when given as a path: the branch's own modules are not looked up.
- **Other branches** are not checked for the new Cargo and Composer package sources, as for the other lock files.

## After 2.5.7: scans that never finish

Found when a scan of a large working folder, with Sparkle's test disk images in `.build`, never finished. A scan that never finishes protects nobody: the person waiting is likely to give up and open the project anyway.

| Bypass | 2.5.7 | Now |
|---|---|---|
| A single `.xz` file with a few bytes after the compressed part. On a Mac, Apple's decompressor loops for ever once the stream has ended if more data follows | The scan never finished, in the app and in `gitstrip-scan` (the Linux scanner uses the `xz` tool and was not affected) | Reported at once as a compressed file that could not be read, as gzip files with data after them already were. A file cut short, or holding only a header, is reported the same way |
| A PDF with a compressed stream that inflates to gigabytes: 4 MB of PDF became 4 GB in memory | Each stream was inflated whole before the 8 MB that is read was taken, so a slightly bigger PDF could use up the Mac's memory | Each stream is inflated in pieces and cut off at 8 MB |

A scan of a very large folder (over 100,000 files, with build output and dozens of git repositories) also used far more memory than it needed, up to 26 GB: sorting files by depth recomputed every path on each comparison, temporary objects from reading files, git history and evidence were never freed during the scan, and each finding kept up to 2 MB of its file's text twice over. Temporary objects are now freed after each file, snapshot and repository, and a finding keeps at most 256 KB of text for display (the whole file is still checked).

## After 2.5.9: a scan that waits for a password

Found when a scan of a large working folder stopped and never finished, with no message.

| Bypass | 2.5.9 | Now |
|---|---|---|
| A password-protected zip inside another archive. Asked to open it, `bsdtar` asks for the password at the terminal | Run from a terminal, `gitstrip-scan` stopped there for ever: `bsdtar` runs in the background, so macOS pauses it as soon as it reads the terminal. In the app, with no terminal, `bsdtar` asked thousands of times before giving up | `bsdtar` is always given a password, so it never asks: the archive is reported at once as password-protected (high risk), as it already was when `bsdtar` said so itself |

`gitstrip-scan` also said nothing until a scan finished, so a slow scan and a stuck one looked the same. It now says every 15 seconds how long the scan has taken and what it is doing. Ctrl+C used to leave the scan's temporary copies of the project behind (one stopped scan of a large folder left 81 MB); it now deletes them, and stops the tools it started. Each temporary folder also names the process that made it, so copies left by a scan that was killed outright are deleted by the next scan.

In 2.5.10 itself, two more ways copies were left behind came to light: `gitstrip-scan` never deleted its copy when a scan finished normally (114 MB for a large folder), and a copy holding read-only folders, as a system image does, could not be deleted at all. 2.5.11 deletes the copy whenever a scan ends, makes read-only folders writable before deleting them, and renames a copy before deleting it, so one that cannot be deleted completely is still recognised and deleted later.
