# Updates

## The Mac app

GitStrip 2.4.0 and later update themselves with [Sparkle](https://sparkle-project.org). Once a day (or when you choose *GitStrip ▸ Check for Updates…*) GitStrip reads the update feed, `https://github.com/GitStrip/gitstrip/releases/latest/download/appcast.xml`, and asks before installing, unless automatic installs are switched on in **Settings**. Both the daily check and automatic installs can be switched on or off there. When GitStrip is running from the menu bar only, a found update is announced with a notification rather than a window.

An update is installed only if the disk image is signed with GitStrip's own EdDSA update key **and** the app inside is signed with the same Developer ID (District5 Ltd), so neither a tampered feed nor a swapped download can install anything. The request for the feed carries no information about you: Sparkle's system profile is switched off.

**Older copies (2.3.0 and earlier)** read `latest.json` from the latest release and show a "new version available" link to a page under `https://github.com/GitStrip/` only. Install 2.4.0 or later by hand once, from the [latest release](https://github.com/GitStrip/gitstrip/releases/latest); after that, updates install themselves.

**Homebrew.** If you installed with `brew install --cask gitstrip/tap/gitstrip`, `brew upgrade` keeps it current, and the app's own updates work too.

## Editor extensions

- **VS Code** (and Cursor, Windsurf, VSCodium): the extension reads `https://gitstrip.github.io/vscode/latest.json` at most once a day and offers to install a newer version, after checking the download against the SHA-256 published there. **GitStrip: Check for Extension Updates** checks now; `gitstrip.checkForUpdates` turns the daily check off.
- **JetBrains IDEs:** with `https://gitstrip.github.io/jetbrains/updatePlugins.xml` added as a plugin repository, new versions arrive as normal plugin updates. A plugin installed from disk has to be updated the same way.

## GitHub Action

`uses: GitStrip/gitstrip@v2` always runs the newest 2.x release. Pin a full version such as `@v2.4.0` to stay on one; see [Choosing a version](ci.md#choosing-a-version).

How releases and the update feeds are produced is in [Building and releasing](building-and-releasing.md#releasing).
