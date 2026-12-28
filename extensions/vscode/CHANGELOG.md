# Changelog

## 2.5.11

- A downloaded update is deleted once it is installed. `gitstrip-scan` 2.5.11 deletes its temporary copy of the project whenever a check ends, including when the extension stops a check that runs too long.

## 2.5.10

- No changes to the extension. `gitstrip-scan` 2.5.10 no longer stops for ever on a password-protected archive, and deletes its temporary copies when a check is stopped or times out.

## 2.5.9

- No changes to the extension. GitStrip for macOS and `gitstrip-scan` 2.5.9 scan large folders much faster, which speeds up the extension's full check.

## 2.5.8

- No changes to the extension. GitStrip for macOS and `gitstrip-scan` 2.5.8 fix scans that never finished or used too much memory, which the extension's full check relies on.

## 2.5.7

- The basic check knows Python linter plugins, Dart analyser plugins, Bazel forks, sbt Java agents, Pi's `.pi` folder and Rust and Composer packages from elsewhere.
- Gradle and Bundler settings are read the way Java and Bundler read them.
- Names are compared in lower case, as a Mac or Windows opens them.
- The `.agents` skills folder and other assistant folders are included.

## 2.5.6

- The basic check (used when GitStrip for macOS isn't installed) now finds Gradle settings that load a Java agent, use a Java from inside the project or download Gradle or Java from elsewhere; a `uv.toml` that downloads Python from another address; a `.bundle/config` gem mirror; and Antigravity, Amp, Mistral Vibe and Tabnine settings.

## 2.5.5

- Released alongside GitStrip 2.5.5, which stops reporting a pulled repository's own files as risky content on other branches.

## 2.5.4

- Released alongside GitStrip 2.5.4, which fixes 13 ways around its checks found in a seventh round of bypass testing, and finds Gradle, uv and Bundler settings that load code or packages from elsewhere.

## 2.5.3

- Released alongside GitStrip 2.5.3, which stops a checked-out repository's own files being reported as risky content on another branch.

## 2.5.2

- Released alongside GitStrip 2.5.2, which fixes 21 ways around its checks found in a sixth round of bypass testing, and finds Composer install scripts, packages from outside the public registries and toolchains taken from the project.

## 2.5.1

- Released alongside GitStrip 2.5.1, which fixes a GitHub Action report problem when a job has more than one GitStrip step.

## 2.5.0

- Released alongside GitStrip 2.5.0, whose GitHub Action and command line can allow findings a project trusts, pinned to the file's contents.

## 2.4.5

- Released alongside GitStrip 2.4.5, which fixes 17 ways around its checks found in a fifth round of bypass testing.

## 2.4.4

- Released alongside GitStrip 2.4.4, which checks mise and pnpm settings on other branches and lists files you moved back from the holding area.

## 2.4.3

- Released alongside GitStrip 2.4.3, which catches tool settings hidden behind links, reads package.json the way npm does, and is now available in Italian.

## 2.4.2

- Released alongside GitStrip 2.4.2, which can check any branch it did not check by itself, shows the full path of what it checked, and no longer shows a clean result when a malicious branch sits beside a clean one.

## 2.4.1

- Released alongside GitStrip 2.4.1, which reports fewer false alarms in ordinary web projects (husky, build output, bundled libraries) while still catching real threats.

## 2.4.0

- Updates are now announced through GitStrip's website, so they keep working wherever the extension's code lives.
- Released alongside GitStrip 2.4.0.

## 2.3.0

First release of the GitStrip extension for VS Code (and Cursor, Windsurf and VSCodium), kept in step with GitStrip 2.3.0.

- Checks every folder you open, in Restricted Mode, before you trust it.
- Uses `gitstrip-scan` from GitStrip for macOS when it is installed, and a basic built-in check when it is not.
- Warns with a modal message when something on disk would run by itself: git hooks, git settings that run commands, VS Code tasks that run when the folder opens, npm install scripts, AI-assistant and MCP settings, dev containers and more.
- A read-only details view, Problems panel entries on the affected files, and a status bar shield.
- “I Know This Project”, stored in your editor (never in the project), so you can keep working on your own projects; it warns again if anything changes.
- Offers updates: at most once a day it reads a small manifest from gitstrip.github.io; if you choose Update, the new version is downloaded from GitHub Releases and checked against the manifest’s SHA-256 before installing.
