# Test fixtures. Every hook in here is fake

These archives exist to exercise GitStrip. The hooks are made to **look** like real fake-interview malware, but they are harmless:

- Every hook, config command and script stops on its first command (`exit 0`, `process.exit(0)` or `raise SystemExit(0)`). If git does run one, all you'll see is a line like `[gitstrip fixture] fake 'post-checkout' hook ran and did nothing.`
- Everything after that line is inert text that never runs.
- Domains use the reserved `.invalid` TLD, which never resolves. IPs are documentation-only addresses (192.0.2.x, 198.51.100.x, 203.0.113.x).
- The base64 "payloads" decode to a harmless `echo`.
- The "compiled" hook in 07 and the "JPEG" in 13 are fake Mach-O headers followed by text. They are not programs.
- Links in 11 and 13 point at paths under `/nonexistent-gitstrip-fixture/`, which do not exist.
- The PDF's JavaScript is `app.alert('GITSTRIP TEST FIXTURE - harmless')`; the macro "project" is eight signature bytes and a label.

| Archive | What it contains |
|---|---|
| `01-clean-project.zip` | A normal repository with only `.sample` hooks. Should come out clean. |
| `02-all-hook-types.zip` | All 28 git hook types, in shell, Node and Python styles, plus a hidden helper in `.git/hooks/.node_cache/`. |
| `03-take-home-task.zip` | A realistic "assessment": `post-checkout` stealer, a disguised `pre-commit`, an npm `postinstall` script and a VS Code `folderOpen` task. |
| `04-hookspath-redirect.tar.gz` | `core.hooksPath` pointing at `.github/.cache/hooks`, plus `core.fsmonitor`, a smudge filter and a shell alias. |
| `05-submodule-and-project-hooks.zip` | Hooks in a submodule's git folder, `.husky/` and `.githooks/`, and a `prepare` script that arms them. |
| `06-bare-server-repo.tar.xz` | A bare repository with server-side hooks. |
| `07-obfuscated-binary-and-links.zip` | Bidi/invisible-character tricks, a "binary" hook, a hook symlinked outside the project, and a worktree link outside the archive. |
| `08-ordinary-lint-hook.zip` | A genuine-looking `npx lint-staged` hook. Rated *caution*, not critical. |
| `09-nested-archives.zip` | A zip containing a tar.gz containing a 7z, each with a hooked repo, plus a zip disguised as `fonts.dat` and a password-protected zip (`interview2026`). |
| `10-hooks-on-another-branch.zip` | A hook in `.git/hooks`, and a second branch whose content carries `.githooks/` and an install script that would set `core.hooksPath`. |
| `11-bypass-attempts.tar.gz` | Nine repositories, one per bypass of GitStrip 1.0: symlinked hooks folder, `[core] hooksPath` on the header line, `config.worktree`, a continued `fsmonitor` value, `include.path`, a symlinked config (plus a project link to a secret outside), upper-case `.GIT`, `.git` as a link, upper-case `[CORE] HooksPath`. Every one runs its marker hook with real git from the original; none from the cleaned copy. |
| `12-editor-ai-and-tool-configs.zip` | `.vscode` (folderOpen task, `git.path`, `mcp.json`), `*.code-workspace`, `.idea`, `.devcontainer`, `.claude`, `.mcp.json`, `CLAUDE.md` with a prompt injection, `.cursor`, `.envrc`, `.yarnrc.yml` with `yarnPath`, `.npmrc` `script-shell`, `.pnpmfile.cjs`, a bundled `node_modules`, pre-commit and lefthook configs. |
| `13-code-hidden-in-files.zip` | A PNG with a script appended after `IEND`, a "JPEG" that is a (fake) Mach-O, a PDF whose JavaScript action is inside a compressed object stream and behind a `#61`-escaped name, an SVG with `onload`, a base64 payload in JSON and a reversed one in CSS, a `.command` file, an opaque executable blob, a name with a right-to-left override, `__MACOSX`, a link to `~/.aws/credentials`, and a `.docm` with a macro project. |
| `14-zip-differential.zip` | The central directory says `docs/hooks/post-checkout`; the local header says `.git/hooks/post-checkout`. `unzip` writes the harmless name; Finder/`ditto` and `bsdtar` write a live hook. |
| `15-name-collisions.tar` | `.git/hooks/post-checkout` and `.git/HOOKS/Post-Checkout` (and two `README.md` entries): on a Mac the later entry silently overwrites the earlier. |
| `16-bypass-round-two.tar.gz` | Second-round bypasses: `core.worktree` climbing out of the project (s1 — with real git it would write into `/tmp/gitstrip-fixture-victim`), a git folder with `HEAD` linked into `refs/` reached through a `.git` file (s2), a repository hidden inside `.vscode` (s3), an extensionless executable `#!` script (s4), a named pipe (s5), and a worktree whose `commondir` names a folder with no `HEAD`, where git still finds hooks (s6). |
| `17-zstd-archive.tar.zst` | A hooked task packed with zstd, a format GitStrip 1.0 refused. |
| `18-round-three.tar.gz` | Third-round cases, each run by real git from the original and not from the cleaned copy: a project subfolder laid out as a git folder whose HEAD has text after the object id (t1 — git accepts it, so `git status` inside `src/` runs its `fsmonitor`), a `.git` file written `gitdir:  meta` with two spaces, which git reads as a folder named ` meta` (t2), an interrupted interactive rebase with an `exec` line queued, which `git rebase --continue` would run (t3), and a config with Windows line endings and a CRLF comment (t4). |
| `19-editor-builds-and-environments.zip` | Code that runs when a project is opened in an editor, with no `.vscode` or `.idea`: a Python task shipping `.venv` with a `.pth` start-up line (and a second environment renamed `runtime/`), a Rust task with `build.rs` and a `.cargo/config.toml` compiler wrapper, and a Gradle task whose wrapper downloads Gradle from a `.invalid` mirror. Environments, `.cargo` and the wrapper settings are removed; the build scripts are warned about. |
| `20-clean-main-bad-docs-branch.zip` | The "now run `git checkout docs`" scam. The checked-out `main` branch is clean; the `docs` branch adds a VS Code `folderOpen` task, a `.husky` hook, a vendored folder laid out as a git repository with an `fsmonitor` command, and a zip disguised as `assets/fonts.dat` holding a hooked repository. Nothing is on disk until you switch branches, so only the history scan finds it. |

Regenerate: `python3 -I Scripts/make_fixtures.py`
