# Privacy

GitStrip has no accounts, no telemetry and no analytics. What it checks, and what you tell it about the people who sent it, stays on your computer unless you export it.

## The Mac app

**What is stored, and where.** Everything stays on this Mac: evidence records in `Evidence/`, held originals in `Quarantine/`, sandbox copies in `Sandboxes/`, the built-in sandbox's kernel and images in `VM/` (all under `~/Library/Application Support/GitStrip/`), and settings in GitStrip's preferences. GitStrip sends nothing anywhere, except the downloads you ask for (a link you check, the sandbox image, and the built-in sandbox's Linux kernel and init image the first time) and a daily request for the update feed on GitHub (if left switched on in Settings), which carries no information about you (Sparkle's system profile is switched off).

- **Evidence records are encrypted.** They hold personal details — yours and the scammer's — so record files and screenshots are encrypted with AES-256-GCM, with a random key kept in your login keychain as "GitStrip evidence key". The key never leaves the Mac. Exported PDFs and JSON are not encrypted: store and send them with care. Details in [Evidence and PDF reports](evidence-and-reporting.md#evidence-and-pdf-reports).
- **Records are deleted on a schedule**: after 3 months by default (30 days to a year in Settings), unless you mark one **Keep until I delete it**. GitStrip notifies you three days before anything is deleted.
- **Checking a link** downloads the host's snapshot into a private folder. The request carries no cookies or personal details ([Checking a link](using-the-app.md#checking-a-link)).
- **VirusTotal lookups** send only the file's SHA-256, and only when you click ([Getting it taken down](evidence-and-reporting.md#getting-it-taken-down)).
- **The sandbox** has internet access by default so that `npm install` works; it can be switched off. It sees a copy of the project and nothing else of your Mac ([the sandbox](sandbox.md)).

On Linux, the command-line scanner keeps its evidence key in `~/.config/gitstrip/evidence.key` (0600).

## Editor extensions

- **VS Code extension:** nothing about your projects leaves your computer. The only network requests are the optional update check — at most once a day it reads `https://gitstrip.github.io/vscode/latest.json`, which names the latest version — and, only if you choose **Update**, the download of the new `.vsix` from GitHub over HTTPS, checked against the SHA-256 in that file. Turn the check off with `gitstrip.checkForUpdates`. See [extensions/vscode/README.md](../extensions/vscode/README.md#privacy).
- **JetBrains plugin:** no network at all. The IDE itself checks the plugin repository for updates if you added it. See [extensions/jetbrains/README.md](../extensions/jetbrains/README.md#privacy).

Both run GitStrip's scanner, when it is installed, with `--no-record`, so editor checks leave no evidence record.

## GitHub Action

The action downloads `gitstrip-scan` from the GitStrip release on GitHub, checks its SHA-256 and runs it with `--no-record`. The results stay in your workflow run. See [Checking repositories in CI](ci.md).
