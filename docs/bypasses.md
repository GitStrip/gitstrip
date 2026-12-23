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
