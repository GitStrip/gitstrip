# Command line: `gitstrip-scan`

`gitstrip-scan` is GitStrip's scanner without the window. It uses the same rules as the app, checks archives, folders and links, can write a cleaned copy and a PDF report, and prints JSON for scripts, CI and editors. Its output is always in English, so scripts read the same words whatever language the app is in.

- [Installing it](#installing-it)
- [Examples](#examples)
- [Options](#options)
- [Progress and stopping a scan](#progress-and-stopping-a-scan)
- [Exit status](#exit-status)
- [JSON output](#json-output)
- [Environment variables](#environment-variables)
- [Building the scanner from source](#building-the-scanner-from-source)

## Installing it

**Mac, with Homebrew.** `brew install --cask gitstrip/tap/gitstrip` installs the app and puts `gitstrip-scan` on your `PATH`.

**Mac, from the disk image.** The scanner ships inside the app. To use it from Terminal:

```sh
ln -s /Applications/GitStrip.app/Contents/MacOS/gitstrip-scan /usr/local/bin/
```

**Linux** (x86-64 and ARM64). The same scanner is attached to every release. It needs `bsdtar` (package `libarchive-tools`) and `zip`.

```sh
curl -fsSLO https://github.com/GitStrip/gitstrip/releases/latest/download/gitstrip-scan-linux-$(uname -m).tar.gz
tar -xzf gitstrip-scan-linux-$(uname -m).tar.gz
./gitstrip-scan take-home-task.zip
```

Each archive has a `.sha256` file next to it on the release page. PDF reports, screenshots, the quarantine flag and the Mac check are macOS-only, and compressed PDF streams are not opened on Linux (see [Other platforms](building-and-releasing.md#other-platforms)).

## Examples

```sh
gitstrip-scan ~/Downloads/take-home-task.zip
gitstrip-scan task.zip --strip-to task-clean.zip --report task.pdf --notes "LinkedIn, 'Acme Crypto', 3 Dec"
gitstrip-scan https://github.com/owner/task --ref feature-x   # check a link without cloning
gitstrip-scan --list-rules      # the rule tables in docs/rules.md
gitstrip-scan --list-rules-json # the same catalogue as JSON (also in rules.json)
gitstrip-scan --list-records    # evidence records (app and CLI)
gitstrip-scan --record-pdf <id> report.pdf   # the full PDF, including details and screenshots added in the app
gitstrip-scan --check-mac       # read-only check for traces of fake-interview malware
gitstrip-scan --sandbox task-clean.zip [--runtime docker]   # prepare a sandbox and print its start script
```

The CLI never moves the file you give it. A link is checked the same way as in the app ([Checking a link](using-the-app.md#checking-a-link)); `--check-mac` is described in [Check this Mac](using-the-app.md#check-this-mac), and `--sandbox` in [the sandbox](sandbox.md).

## Options

```
gitstrip-scan <archive-or-folder-or-link> [--ref <branch>] [--strip-to <output-archive>] [--report <file.pdf>] [--notes <text>] [--quiet]
                     [--json] [--fail-on caution|high|critical] [--skip <path>]... [--allow-file <file>] [--allow-lines] [--no-record]
gitstrip-scan --list-rules | --list-rules-json
gitstrip-scan --list-records
gitstrip-scan --record-pdf <record-id> <file.pdf>
gitstrip-scan --check-mac
gitstrip-scan --sandbox <cleaned-archive-or-folder> [--runtime appleContainer|docker|podman]
```

| Option | What it does |
|---|---|
| `--ref <branch>` | For a link: the branch to download. Give the one you were told to use; scammers sometimes keep the default branch clean. |
| `--strip-to <file>` | Write a cleaned copy, then reopen it from scratch and check it again. |
| `--report <file.pdf>` | Write a PDF evidence report (macOS only; `--record-pdf` on Linux writes the record as JSON instead). |
| `--notes <text>` | Add a note to the evidence record, such as who sent the file and how. |
| `--quiet` | Leave out the indicator lines under each finding, the progress and the list of removed items. |
| `--json` | Print the result as JSON on standard output; progress and the readable report go to standard error. |
| `--fail-on <risk>` | Exit with 1 only for findings at this risk or above (`caution`, `high` or `critical`), whether they can be stripped or not. |
| `--skip <path>` | Leave out findings under this path (repeatable). A path matches whole path components, at the top of the scan or just below its single top folder (when everything is in one folder, as in most archives) — useful for a folder of deliberate test samples. A finding inside a nested archive is skipped when the archive itself is under the path. |
| `--allow-file <file>` | Let through findings listed in this file: a path with the fingerprint of its contents, or with a rule (see [the allow list](ci.md#trusting-a-file-the-allow-list)). A finding whose fingerprint no longer matches is reported as changed since it was allowed. The scanner never reads an allow list from what it is scanning unless you name one here. |
| `--allow-lines` | Print, under each finding, the line that would allow it as it is now, or why it has none. |
| `--no-record` | Keep no evidence record of this scan (used by CI and the editor extensions). Records are only kept for archives, not folders. |

## Progress and stopping a scan

A large folder can take a few minutes. While a scan runs, `gitstrip-scan` writes a line to standard error every 15 seconds saying how long it has taken and what it is doing, for example:

```
  still working, 1m 30s so far: reading the git history in project/vendor/lib
```

Nothing in a scan waits for you to type anything. A password-protected archive is reported as one that could not be checked (high risk), not opened.

Press Ctrl+C to stop a scan. It stops the tools it started (`bsdtar`, `git`) and deletes its temporary copies, then exits with status 130. A scan always deletes its temporary copies when it ends. If it is killed outright (`kill -9`, or an editor's time limit), the next scan deletes them.

## Exit status

| Status | Meaning |
|---|---|
| 0 | Nothing to strip and nothing high-risk or critical (or, with `--strip-to`, a verified clean copy and nothing serious left behind). |
| 1 | Something to strip, or a high-risk or critical finding, including ones stripping can't remove, such as risky content on another branch or suspicious source code. |
| 2 | An error: the scan could not finish. |
| 130 | Stopped with Ctrl+C (143 when told to stop with `kill`). |

With `--fail-on <risk>`, 1 means a finding at that risk or above, whether it can be stripped or not, and nothing else counts. The GitHub Action uses `--fail-on high`.

Before 2.5.6, a project whose only findings could not be stripped gave 0 without `--fail-on`.

## JSON output

`--json` prints one JSON object (`JSONReport`, defined in [`Sources/GitStripCore/JSONReport.swift`](../Sources/GitStripCore/JSONReport.swift)). It is what the [GitHub Action](ci.md) and the editor extensions read. Fields are only ever added, never renamed or removed; `schema` goes up if that ever has to change.

| Field | Meaning |
|---|---|
| `schema` | Format version, currently `1`. |
| `tool`, `version` | `gitstrip-scan` and its version. |
| `target` | What was scanned, as given. |
| `scannedFiles` | Number of files checked. |
| `repositories`, `nestedArchives` | Git repositories and archives found inside. |
| `counts` | Findings by risk (`info`, `caution`, `high`, `critical`) and by action (`remove`, `warn`). |
| `findings` | One object per finding, below. |
| `allowed` | With `--allow-file`: the findings the allow list let through, in the same form. They are not in `findings` or `counts`. |
| `allowList` | With `--allow-file`: `file`, the number of `entries`, `unused` lines that matched nothing and `problems` (lines that could not be read). |

Each finding has `rule` (the ID from [What GitStrip checks](rules.md)), `title`, `kind`, `risk`, `action` (`remove`: GitStrip strips it from a cleaned copy; `warn`: it cannot be cleaned, so read it), `path` (inside the scanned folder or archive), `container` (the nested archive it is in, if any), `name`, `trigger` (when it would run), `summary`, `indicators` (content rules that matched, each with `rule`, `title`, `risk` and line numbers in `lines`) `excerpt` (the start of a text file, at most 4,000 characters; absent for binary files), `fingerprint` (what an allow list pins: the file's SHA-256, or a digest of a folder or link; absent when it cannot be pinned), `allowLine` (the line that would allow it; absent when there is none), `allowNote` (why there is no line, when there is none) and, with `--allow-file`, `changedSinceAllowed` when the allow list had its path with a fingerprint that no longer matches. Everything in `path`, `name` and `excerpt` comes from the scanned project, so treat it as untrusted text.

The rule catalogue itself is published as [`rules.json`](../rules.json) (`--list-rules-json`).

## Environment variables

Set `GITSTRIP_EVIDENCE_DIR`, `GITSTRIP_QUARANTINE_DIR` and `GITSTRIP_SANDBOX_DIR` to keep records, held files and sandboxes somewhere else, `GITSTRIP_RETENTION_DAYS` to override the retention period, and `GITSTRIP_WATCH_DIR` to make the watcher watch one test folder instead of Downloads.

## Building the scanner from source

```sh
swift build
.build/debug/gitstrip-scan TestFixtures/09-nested-archives.zip
```

On Linux, build only the scanner: `swift build --product gitstrip-scan`, with `bsdtar` from `libarchive-tools` and `zip` installed. See [Building and releasing](building-and-releasing.md).
