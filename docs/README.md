# GitStrip documentation

The [main README](../README.md) covers what GitStrip is and how to install it. The rest is here.

## Using GitStrip

| Page | What it covers |
| --- | --- |
| [Questions people ask](faq.md) | Can cloning run malware? Is `npm install` safe? Can opening a folder in VS Code run code? I already ran it. |
| [Using the app](using-the-app.md) | Checking files, folders and links, the holding area, automatic checks of Downloads and project folders, and Check this Mac. |
| [Before you run it: the sandbox](sandbox.md) | Running a project in a Linux virtual machine or container that sees nothing of your Mac. |
| [Evidence, reports and takedowns](evidence-and-reporting.md) | The evidence record, the PDF report, where to report and how to get the repository or profile taken down. |
| [Privacy](privacy.md) | What GitStrip stores, where, and the few network requests it makes. |
| [Updates](updates.md) | How the app, the editor extensions and the GitHub Action stay up to date. |

## How it works

| Page | What it covers |
| --- | --- |
| [How GitStrip works](how-it-works.md) | The seven steps of a check, how GitStrip avoids running anything, the git config safe list, files that hide code, other branches, and limits. |
| [What GitStrip checks](rules.md) | Every rule, its risk and what GitStrip does about it (generated from the source). |
| [Bypasses found and fixed](bypasses.md) | Ways past earlier versions, and how each was closed. |

## Developers and teams

| Page | What it covers |
| --- | --- |
| [Command line](command-line.md) | `gitstrip-scan` on macOS and Linux: options, exit status, JSON output. |
| [Checking repositories in CI](ci.md) | The GitHub Action (`GitStrip/gitstrip@v2`), its inputs and outputs, and other CI systems. |
| [VS Code extension](../extensions/vscode/README.md) | For VS Code, Cursor, Windsurf and VSCodium. |
| [JetBrains plugin](../extensions/jetbrains/README.md) | For IntelliJ IDEA, PyCharm, WebStorm and the other JetBrains IDEs. |
| [Building and releasing](building-and-releasing.md) | Building, testing, test fixtures, signing, notarising, releases and the update key. |
| [Contributing](../CONTRIBUTING.md) | Adding a rule, a fixture, a Mac-check indicator or a reporting contact. |
| [Security policy](../SECURITY.md) | Reporting a flaw in GitStrip privately. |

## Press and promotional material

Free to reuse when writing about GitStrip or warning people about fake job interview scams.

| File | What it is |
| --- | --- |
| [`GitStrip-overview.pdf`](GitStrip-overview.pdf) | Two-page A4 overview: the scam, the warning signs, what GitStrip checks, what to do if targeted, and how organisations can use it. |
| [`media/gitstrip-hero.svg`](media/gitstrip-hero.svg) | The README banner, as a scalable vector. |
| [`media/gitstrip-social.png`](media/gitstrip-social.png) | The same banner at 1280×640, GitHub's social preview size; also suits link previews and slides. |

The PDF is built from [`promo/overview.html`](promo/overview.html). After editing it or the SVG, run `Scripts/make-promo.sh` (needs Google Chrome) to rebuild the PDF and PNG.
