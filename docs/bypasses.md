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
