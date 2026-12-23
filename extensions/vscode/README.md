# GitStrip for VS Code

**A recruiter sent you a coding test or take-home task? Open it in VS Code and GitStrip tells you, before you trust the folder, whether anything in it would run code on your computer by itself.**

Fake job interview scams (also tracked as *Contagious Interview*) hand developers a project that installs malware as soon as it is used: a git hook that runs on the first `git checkout`, a VS Code task that runs when the folder opens, an npm `postinstall` script, or settings that make an AI assistant run commands. The malware steals SSH keys, browser passwords and crypto wallets.

This extension is part of [GitStrip](https://github.com/GitStrip/gitstrip), a free and open-source macOS app from District5 Ltd.

## What it does

- **Checks every folder you open, in Restricted Mode, before you trust it.** It does not need workspace trust, so it runs while VS Code is still protecting you.
- **Warns, never deletes or blocks.** If something would run by itself, you get a warning that says so plainly: *do not trust this folder, keep Restricted Mode, and do not run git, npm or tasks in it.* Cleaning is GitStrip's job, on a copy.
- **Uses GitStrip's full scanner when it is installed** (`gitstrip-scan`, on your `PATH` or in `/Applications/GitStrip.app`). Without it, or if it fails or takes too long, a **basic built-in check** runs instead and says so. The basic check reads files only, never runs anything and never follows symbolic links.
- Shows a **read-only details view** (everything from the project is shown as text, and the page runs no scripts), adds entries to the **Problems** panel on the affected files, and shows a **shield in the status bar**: clean, warnings, known project or checking.
- **Open in GitStrip** (macOS, when the app is installed) hands the folder to GitStrip to make a cleaned copy.

What it looks for: git hooks (including nested repositories and submodules), git settings that run commands (`core.hooksPath`, `core.fsmonitor`, `core.sshCommand`, aliases starting with `!`, filter and diff drivers, `credential.helper`, `include.path` and more), VS Code tasks set to run when the folder opens, workspace settings that point at programs or change the terminal, npm install scripts, `.husky` and `.githooks` folders, hook manager configs, dev containers, AI-assistant and MCP settings (`.claude`, `.cursor`, `.mcp.json`, `.vscode/mcp.json`), JetBrains run configurations, `.npmrc` and `.yarnrc.yml` settings that run programs or change the registry, bundled `node_modules` and Python environments, `.pth` files and Rust `build.rs`. GitStrip's full scanner also checks archives inside the folder, other branches, tags and stashes, and files that hide code.

## Your own projects (including GitStrip itself)

Some of your own projects will contain things GitStrip warns about — a `.husky` folder, a dev container, a `postinstall` script. Choose **I Know This Project** and GitStrip stops warning about that folder **while the same items are found**. If anything changes (a new hook, task or script appears), it warns again.

This choice is stored in VS Code's own storage on your computer, keyed by the folder's real path, **never in a file inside the project** — otherwise a scammer could ship a file that switches the warning off. **GitStrip: Forget Known Projects** undoes every choice.

For the same reason, the extension's settings can only be changed in your **user** settings. A project's own `.vscode/settings.json` cannot change them, point the extension at a different scanner, or switch it off.

## Commands

- **GitStrip: Check This Folder Again**
- **GitStrip: Check a Folder…** — check any folder without opening it
- **GitStrip: Show Details**
- **GitStrip: Forget Known Projects**
- **GitStrip: Check for Extension Updates**

## Settings (user settings only)

| Setting | Default | |
|---|---|---|
| `gitstrip.enabled` | `true` | Check every folder you open. |
| `gitstrip.scannerPath` | empty | Full path to `gitstrip-scan`. Empty: your `PATH`, then `/Applications/GitStrip.app`. |
| `gitstrip.scanTimeoutSeconds` | `120` | How long `gitstrip-scan` may run before the basic check is used instead. Very large folders can take several minutes. |
| `gitstrip.checkForUpdates` | `true` | Check gitstrip.github.io at most once a day for a newer version of this extension. |

## Privacy

No telemetry, no analytics, no accounts. Nothing about your projects leaves your computer. The **only** network requests are the optional update check — at most once a day it reads a small manifest, `https://gitstrip.github.io/vscode/latest.json`, which names the latest version — and, only if you choose **Update**, the download of the new `.vsix` from GitHub over HTTPS, which is checked against the SHA-256 in the manifest before it is installed. Turn the check off with `gitstrip.checkForUpdates`.

## Install

The extension is published on [GitHub Releases](https://github.com/GitStrip/gitstrip/releases/latest), not the Marketplace. Download `gitstrip-vscode-2.3.0.vsix` (and, if you like, compare `shasum -a 256 gitstrip-vscode-2.3.0.vsix` with the checksum on the release page), then either:

- run `code --install-extension gitstrip-vscode-2.3.0.vsix`, or
- in VS Code, open the **Extensions** view, click **…** at the top, choose **Install from VSIX…** and pick the file.

It also works in **Cursor**, **Windsurf** and **VSCodium** the same way (`cursor --install-extension …`, `windsurf --install-extension …`, `codium --install-extension …`, or Install from VSIX in their Extensions view). Once installed, it offers updates itself.

## Building

```sh
npm install
npm test          # compiles, then runs the unit tests with node:test
npm run package   # writes gitstrip-vscode-<version>.vsix
shasum -a 256 gitstrip-vscode-2.3.0.vsix
```

Attach the `.vsix` to the GitHub release, then update `vscode/latest.json` on gitstrip.github.io:

```json
{"version": "2.3.0", "url": "https://github.com/GitStrip/gitstrip/releases/download/v2.3.0/gitstrip-vscode-2.3.0.vsix", "sha256": "<64 lowercase hex>"}
```

Extra fields are ignored, so more can be added later.

## Licence

MIT. Copyright (c) 2026 District5 Ltd. See [LICENSE](LICENSE).
