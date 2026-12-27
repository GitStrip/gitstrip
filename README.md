# GitStrip: protection from fake job interview malware

<p align="center"><img src="docs/media/gitstrip-hero.svg" width="100%" alt="Don't take the bait: a recruiter's coding test can hide malware that runs the moment you use git. GitStrip finds the hooks, cuts them out, and leaves a clean copy that is safe to open."></p>

**A recruiter sent you a coding test, take-home task or GitHub repository? Check it with GitStrip before you open it, run `npm install`, or switch branches.**

[**Download GitStrip for macOS**](https://github.com/GitStrip/gitstrip/releases/latest) · free and open source · signed and notarised · macOS 14 or later on Apple silicon · [two-page overview (PDF)](docs/GitStrip-overview.pdf)

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/screenshots/result-dark.webp"><img src="docs/media/screenshots/result-light.webp" alt="GitStrip showing a malicious take-home task: the archive has been moved to the holding area, and a hidden git hook is listed with what it does, such as reading passwords and crypto wallets."></picture></p>

GitStrip is a free macOS app that protects software developers from the **fake job interview scam** (also tracked as *Contagious Interview*), where a "recruiter" hands you a project that installs malware the moment you use it. It checks an archive, project folder or repository link for anything that would run code on your Mac by itself — **malicious git hooks**, git settings that run commands, **VS Code tasks** that run when a folder opens, AI-assistant settings, npm install scripts and files that hide code — **before** you extract it, open it in an editor or run a single git command. Drag the file in, read what it finds (shown as plain text, never run), decide what to keep, and save a cleaned copy.

### Signs you are being targeted

- A recruiter contacts you on LinkedIn, Telegram, Discord, Slack or by email, often for a crypto, web3 or well-paid remote role, and moves quickly to a "technical test".
- The task arrives as a zip, a private repository or a link to a GitHub, GitLab or Bitbucket project, with instructions to clone it, run `npm install` / `npm start`, open it in VS Code, or **check out a different branch** (for example `git checkout docs`).
- There is time pressure: "finish it in the next hour", "run it so we can see it working".

Any one of these is reason to check the project with GitStrip first, and to run it only in GitStrip's sandbox.

### How the scam works

A "recruiter" sends a take-home task as a zip, and the repository inside has a malicious hook in `.git/hooks`. Git never copies hooks when you clone, but a zip carries the whole `.git` folder. So the first `git checkout`, `git commit` or `git pull` runs the attacker's code silently, as you, and it steals SSH keys, browser passwords and crypto wallets. The same tasks often carry VS Code tasks that run when the folder opens, AI-assistant settings that run commands, and payloads hidden in images or JSON for the project's own code to load.

More on the website: [how the fake job interview scam works](https://gitstrip.github.io/fake-job-interview-scam/), and [questions people ask](docs/faq.md).

## Install

- **Download:** [GitStrip for macOS](https://github.com/GitStrip/gitstrip/releases/latest) (disk image; open it and drag GitStrip to Applications). macOS 14 or later on Apple silicon. It updates itself, and only installs updates that carry GitStrip's own signature.
- **Homebrew:**

  ```sh
  brew install --cask gitstrip/tap/gitstrip
  ```

  This installs the same app into Applications and puts `gitstrip-scan` on your `PATH`.

Everything is also on the website, [gitstrip.github.io](https://gitstrip.github.io), including the [Linux scanner and editor extensions](https://gitstrip.github.io/download/). For AI assistants, [llms.txt](https://gitstrip.github.io/llms.txt) summarises GitStrip and how to set it up, and [llms-full.txt](https://gitstrip.github.io/llms-full.txt) has all the documentation in one file.

## What it does

- **Checks before anything runs.** Archives, folders and GitHub, GitLab or Bitbucket links are checked in a private temporary folder, without cloning or running anything from them. Every branch, tag and stash of a downloaded repository is checked, and up to 20 other branches of a linked one, not just the one you were shown.
- **Shows, never runs.** Each finding is shown as plain text with invisible characters made visible, a risk rating and the lines that triggered it.
- **Saves a cleaned copy.** Hooks, git settings that run commands, editor and AI-assistant settings and hidden payloads are stripped, every git config is rebuilt from a short safe list, and the copy is checked again from scratch. The original is never modified.
- **Moves malicious files out of the way** into a holding area, and tells you.
- **Watches Downloads** (and folders you choose, such as `~/Code`) from the menu bar, and checks new archives and projects as they arrive. Finder gets a **Check with GitStrip** service.
- **Runs the project in a sandbox** — a Linux virtual machine or container that sees a copy of the project and nothing of your Mac — because cleaned is not the same as safe to run.
- **Checks your Mac** for traces of the malware these scams install.
- **Keeps an encrypted evidence record** and turns it into one PDF for the police or national fraud service (it lists the right ones for your country), the job site, the platforms that can take the attack down, and your bank.

<table><tr>
<td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/screenshots/code-dark.webp"><img src="docs/media/screenshots/code-light.webp" alt="The hook's code shown as plain text, with the line that decodes and runs hidden code marked."></picture><br><sub>The hook's code as plain text, with what each risky line does.</sub></td>
<td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/screenshots/branch-dark.webp"><img src="docs/media/screenshots/branch-light.webp" alt="GitStrip warning that another branch of the repository holds a git hook, an editor task and a hidden repository, although the branch you were shown is clean."></picture><br><sub>The "now run <code>git checkout docs</code>" scam: the other branches are checked too.</sub></td>
</tr></table>

<sub>The screenshots show harmless test files built to look like real scams.</sub>

Details: [Using the app](docs/using-the-app.md) · [How GitStrip works](docs/how-it-works.md) · [The sandbox](docs/sandbox.md) · [Evidence and reporting](docs/evidence-and-reporting.md)

## What it checks

- **Git:** hook files, linked hooks folders, config settings that run commands (`core.hooksPath`, `core.fsmonitor`, `core.sshCommand`, aliases, filter drivers, `include.path`…), interrupted rebases, and risky content on other branches, tags and stashes.
- **Archives:** archives inside archives (up to 6 levels, found by contents as well as name), zips that unpack differently in different tools, colliding names, path traversal and archive bombs.
- **Editors, AI assistants and tools:** `.vscode`, `.idea`, dev containers, Claude Code, Cursor and other AI-assistant settings, `.envrc`, package-manager settings, bundled `node_modules` and Python environments, Cargo and Gradle settings, npm install scripts.
- **Files that hide code:** files whose contents do not match their name, data hidden after images, scripts in SVGs and PDFs, Office macros, encoded payloads, invisible Unicode, links to your secrets, and unrecognised binaries (default-deny).

GitStrip also says plainly what it cannot cover, such as malware in the project's own code. Full reference, generated from the source: [What GitStrip checks](docs/rules.md).

## Editor extensions

They check a project when you open it, before you trust it, and warn you if it contains anything that would run by itself. **They only warn: they never change, delete or block anything.** With the Mac app installed they use its full scanner; otherwise they run a basic check of their own.

**VS Code, Cursor, Windsurf and VSCodium**

1. Download `gitstrip-vscode-<version>.vsix` from the [latest release](https://github.com/GitStrip/gitstrip/releases/latest).
2. In the **Extensions** view, open the **…** menu, choose **Install from VSIX…** and pick the file (or run `code --install-extension gitstrip-vscode-<version>.vsix`).

The extension checks `https://gitstrip.github.io/vscode/latest.json` once a day for a newer version and offers to install it, after checking the download against its published SHA-256. More in [extensions/vscode/README.md](extensions/vscode/README.md).

**JetBrains IDEs** — IntelliJ IDEA, PyCharm, WebStorm, GoLand, PhpStorm, RustRover, CLion, Rider and the rest, version 2024.3 or later

1. Open **Settings ▸ Plugins**, click **⚙** and choose **Manage Plugin Repositories…**
2. Add `https://gitstrip.github.io/jetbrains/updatePlugins.xml`.
3. Search for **GitStrip** on the Marketplace tab and install it. The IDE then keeps it up to date.

Or download `gitstrip-jetbrains-<version>.zip` from the [latest release](https://github.com/GitStrip/gitstrip/releases/latest) and choose **Install Plugin from Disk…** in the same menu. More in [extensions/jetbrains/README.md](extensions/jetbrains/README.md).

## GitHub Action

Fail a job when a pull request, checkout, archive or link contains something that runs by itself. Results appear in the job summary and as annotations on the files. The action is on the GitHub Marketplace as [GitStrip check](https://github.com/marketplace/actions/gitstrip-check).

```yaml
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      - uses: GitStrip/gitstrip@v2
        with:
          fail-on: high
```

If your project relies on something GitStrip flags, such as an install script, list it in `.github/gitstrip-allow` with the fingerprint the job summary gives you, or that `gitstrip-scan . --allow-lines` prints before you push. If the file changes later, GitStrip flags it again. Inputs, outputs, the allow list, versions and other CI systems: [Checking repositories in CI](docs/ci.md).

Show the result in your README with a status badge, or say your project is checked with a fixed one: [![Checked by GitStrip](https://img.shields.io/badge/checked_by-GitStrip-c8322a)](https://gitstrip.github.io). The snippets are in [Showing a badge](docs/ci.md#showing-a-badge).

## Command line

The scanner, `gitstrip-scan`, ships inside the app (Homebrew puts it on your `PATH`) and is also built for Linux.

```sh
gitstrip-scan ~/Downloads/take-home-task.zip --strip-to take-home-task-clean.zip
```

Options, exit status and JSON output: [Command line](docs/command-line.md).

## Privacy

No accounts, no telemetry. Everything GitStrip stores stays on your Mac, and evidence records are encrypted. The only network requests are the downloads you ask for and a daily update check. Details: [Privacy](docs/privacy.md).

## If you already ran it

Use another device to change your passwords and move any crypto, revoke SSH keys and access tokens, and run GitStrip's **Check This Mac**. The website has a step-by-step guide: [Ran a fake recruiter's coding test? What to do now](https://gitstrip.github.io/if-you-ran-it/).

## Documentation

- [Questions people ask](docs/faq.md)
- [Using the app](docs/using-the-app.md): checking files and links, the holding area, automatic checks, Check this Mac
- [Before you run it: the sandbox](docs/sandbox.md)
- [Evidence, reports and takedowns](docs/evidence-and-reporting.md)
- [Privacy](docs/privacy.md)
- [Updates](docs/updates.md)
- [How GitStrip works](docs/how-it-works.md)
- [What GitStrip checks](docs/rules.md) (full rule reference)
- [Bypasses found and fixed](docs/bypasses.md)
- [Command line](docs/command-line.md)
- [Checking repositories in CI](docs/ci.md)
- [Building and releasing](docs/building-and-releasing.md)
- [Press material](docs/README.md#press-and-promotional-material)

## Sponsoring GitStrip

GitStrip is free for everyone it protects, and it will stay that way. Sponsorship pays for new rules, rounds of bypass testing, translations and keeping the reporting contacts up to date.

- **Sponsor the project** through [GitHub Sponsors](https://github.com/sponsors/GitStrip), monthly or once.
- **Companies** that sponsor can be thanked by name here and on the website, if they wish. Job sites, coding-test platforms, recruiters, crypto and web3 companies and security vendors all see the damage these scams do.
- **Hosted scanning API:** for platforms that receive projects from strangers and would rather not run the scanner themselves. See [GitStrip for businesses](https://gitstrip.github.io/for-business/).

To talk about any of these, use the [contact form on the District5 website](https://www.district5.co.uk/contact-us). District5 Ltd makes GitStrip.

## Contributing, security and licence

New tricks become rules and test cases: see [CONTRIBUTING.md](CONTRIBUTING.md), or report one with the [issue templates](https://github.com/GitStrip/gitstrip/issues/new/choose). Report flaws in GitStrip itself privately, as described in [SECURITY.md](SECURITY.md).

GitStrip lowers the risk of a booby-trapped project; it cannot remove it. Read the code before you run it, and run untrusted projects only in the sandbox ([limits](docs/how-it-works.md#limits)).

MIT licence — see [LICENSE](LICENSE). © 2026 District5 Ltd.
