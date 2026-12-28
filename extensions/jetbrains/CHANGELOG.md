# Changelog

## 2.5.11

- No changes to the extension. `gitstrip-scan` 2.5.11 deletes its temporary copy of the project whenever a check ends.

## 2.5.10

- No changes to the extension. `gitstrip-scan` 2.5.10 no longer stops for ever on a password-protected archive, and deletes its temporary copies when a check is stopped or times out.

## 2.5.9

- No changes to the extension. GitStrip for macOS and `gitstrip-scan` 2.5.9 scan large folders much faster, which speeds up the extension's full check.

## 2.5.8

- No changes to the extension. GitStrip for macOS and `gitstrip-scan` 2.5.8 fix scans that never finished or used too much memory, which the extension's full check relies on.

## 2.5.7

- The basic check knows Python linter plugins, Dart analyser plugins, Bazel forks, sbt Java agents, Pi's `.pi` folder and Rust and Composer packages from elsewhere.
- Gradle and Bundler settings are read the way Java and Bundler read them.
- The `.agents` skills folder and other assistant folders are included.

## 2.5.6

- The basic check (used when GitStrip for macOS isn't installed) now finds a `gradle.properties` that loads a Java agent into the Gradle daemon or uses a Java from inside the project, Gradle's daemon Java downloaded from elsewhere, a `uv.toml` that downloads Python from another address, a `.bundle/config` gem mirror, and Antigravity, Amp, Mistral Vibe and Tabnine settings.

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

First release of the GitStrip plugin for JetBrains IDEs (IntelliJ IDEA, PyCharm, WebStorm, GoLand, PhpStorm, RustRover, CLion, Rider and the rest, 2024.3 or later).

- Checks every project as it opens and warns, before you trust it, if anything in it would run code by itself.
- Uses GitStrip's scanner (`gitstrip-scan`) when it is installed, and a built-in basic check otherwise.
- Findings are shown as plain text, most serious first, with what triggers each one and the start of the file.
- "Open in GitStrip" on macOS, to save a cleaned copy.
- "I Know This Project" keeps it quiet about a project you know until what it finds changes.
- Tools menu: Check This Project Again, Show Findings, Forget Known Projects.
- Warn only: never deletes, changes or blocks anything. No telemetry, no network.
