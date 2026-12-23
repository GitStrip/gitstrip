# GitStrip for JetBrains IDEs

A plugin for IntelliJ IDEA, PyCharm, WebStorm, GoLand, PhpStorm, RustRover, CLion, Rider and every other JetBrains IDE (2024.3 or later) that protects you from **fake job interview malware**: a recruiter's "take-home task" that runs code on your computer by itself the moment you open it or use git.

When a project opens, GitStrip checks it for anything that would run by itself:

- git hooks (also in submodules and nested repositories) and git settings that run programs (`core.hooksPath`, `core.fsmonitor`, `core.sshCommand`, aliases starting with `!`, filter and diff drivers, `include.path`…)
- JetBrains run configurations, **startup tasks** and File Watchers (`.idea`, `.run`)
- Gradle and Maven builds that the IDE imports on open, and a Gradle wrapper that downloads "Gradle" from somewhere other than services.gradle.org
- npm install scripts (`preinstall`, `postinstall`, `prepare`…), `.npmrc`, `.yarnrc.yml`, `.pnpmfile.cjs`, a bundled `node_modules`
- VS Code tasks that run when the folder opens, AI assistant and MCP settings (`.claude`, `.cursor`, `.mcp.json`…), dev containers
- Rust build scripts and procedural macros, `.cargo` settings, bundled Python environments and `.pth` start-up files

## What it does, and what it never does

- **It only warns.** It never deletes, changes or blocks anything. To clean a project, open it in [GitStrip for macOS](https://github.com/GitStrip/gitstrip), which saves a cleaned copy and leaves the original alone.
- If something in the project would run by itself, you get a warning that stays on screen until you close it, with **Show Details**, **Open in GitStrip** (macOS, when GitStrip is installed) and **I Know This Project**. If the project is not trusted yet, a dialog also tells you to keep it in safe mode: don't trust it, and don't run git, Gradle or Maven sync, npm or run configurations until you have read what was found.
- Findings inside archives in the project, and on other git branches, tags or stashes, get a quieter note: they are not on disk yet, but extracting the archive or switching branch would put them there.
- Details are shown as plain text, most serious first: what triggers each finding, why it was flagged (with line numbers) and the start of the file. Nothing from the project is run or rendered.

Tools menu: **GitStrip: Check This Project Again**, **GitStrip: Show Findings**, **GitStrip: Forget Known Projects**. Settings ▸ Tools ▸ GitStrip: scanner path and time limit.

### Full check and basic check

If GitStrip for macOS is installed, the plugin runs its scanner, `gitstrip-scan` (on your `PATH`, or inside `/Applications/GitStrip.app`; you can set another path in Settings). It is run directly, never through a shell, with a time limit (120 seconds by default). Without it, or if it fails or takes too long, the plugin runs its own **basic check** and says so. The basic check only reads files: it never runs anything, never follows a symbolic link, stays inside the project and stops at fixed limits. It looks at the places listed above by name; GitStrip's full check also reads every file by content, opens archives and checks other branches.

### "I Know This Project"

Some projects you know really do contain hooks or settings: your own, or GitStrip's own repository with its test fixtures. **I Know This Project** remembers the project's current findings (a fingerprint of every finding's rule, path and risk). While they stay the same, there is no warning. If anything changes, such as a new hook, setting or script, it warns again. **Forget Known Projects** clears the list.

### Why settings never live in the project

Everything the plugin remembers (scanner path, time limit, known projects) is stored in the IDE's own settings (`gitstrip.xml` in the IDE's options folder, not synced), **never in a file inside the project**. There is no ignore file. A project could otherwise silence the plugin or point it at its own "scanner". For the same reason a `gitstrip-scan` inside the project, or on a relative `PATH` entry such as `node_modules/.bin`, is never used.

### Privacy

No telemetry and no network: the plugin sends nothing anywhere. It reads the project on your computer and, if you have it, runs GitStrip's scanner with `--no-record`, so the scanner keeps no evidence record of editor checks.

### When does it run?

As early as a plugin can: as soon as the project opens. For a project the IDE has not seen before, JetBrains first asks whether to trust it; choose **Preview in Safe Mode** for anything a recruiter sent you, and GitStrip checks it straight away. JetBrains offers no public way for a plugin to run before that dialog (the classes behind it are internal), so if you choose **Trust Project**, the IDE can start a Gradle or Maven import at the same time as GitStrip's check. That is why GitStrip's advice is: don't trust a project you have not checked.

## Install

The plugin is published on GitHub, not on the JetBrains Marketplace.

### From disk

1. Download `gitstrip-jetbrains-<version>.zip` from the [latest GitStrip release](https://github.com/GitStrip/gitstrip/releases/latest). Don't unzip it.
2. In the IDE: **Settings ▸ Plugins ▸ ⚙ ▸ Install Plugin from Disk…**, choose the zip, and restart the IDE if asked.

### With updates (custom plugin repository)

1. **Settings ▸ Plugins ▸ ⚙ ▸ Manage Plugin Repositories…**
2. Add `https://gitstrip.github.io/jetbrains/updatePlugins.xml` and press OK.
3. Search the **Marketplace** tab for "GitStrip" and install it. New versions then arrive as normal plugin updates.

## Build

Needs JDK 21. The Gradle wrapper downloads everything else (Gradle, Kotlin, and IntelliJ IDEA 2024.3 to compile against).

```sh
./gradlew test buildPlugin       # build/distributions/gitstrip-jetbrains-<version>.zip
./gradlew verifyPlugin           # JetBrains' plugin verifier, against 2024.3 and a current IDE
./gradlew runIde                 # try it in a sandboxed IDE
```

With Docker instead of a local JDK:

```sh
./build-in-docker.sh 2.3.0 ~/Desktop/release   # → ~/Desktop/release/gitstrip-jetbrains-2.3.0.zip
```

It copies the sources to a temporary folder (Docker Desktop cannot mount some external drives), runs `./gradlew test buildPlugin verifyPluginStructure` in the `eclipse-temurin:21-jdk` container with `-PpluginVersion=<version>` (no file is changed), keeps Gradle's downloads in the Docker volume `gitstrip-jetbrains-gradle`, copies the zip out and removes the temporary folder. It stops with an error if any step fails.

The basic-check tests also run against extracted copies of GitStrip's harmless test fixtures when `GITSTRIP_FIXTURES` (for Gradle or `build-in-docker.sh`) points at a folder holding them (`03-take-home-task/`, `12-editor-ai-and-tool-configs/`, `19-editor-builds-and-environments/`, `01-clean-project/`, each unzipped from `TestFixtures/`); otherwise those tests are skipped.

## Release

1. Set `pluginVersion` in `gradle.properties` (kept in step with the app) and add the changes to `CHANGELOG.md`.
2. `./gradlew test buildPlugin verifyPlugin` (or `./build-in-docker.sh <version> <output-dir>`).
3. Attach `build/distributions/gitstrip-jetbrains-<version>.zip` to the GitHub release `v<version>` of `GitStrip/gitstrip`.
4. `./make-update-xml.sh <version> 243` and publish the resulting `updatePlugins.xml` as `jetbrains/updatePlugins.xml` in the `gitstrip.github.io` repository.

## Licence

MIT, from District5 Ltd. See [LICENSE](LICENSE).
