# Checking repositories in CI

The GitStrip GitHub Action scans a checkout, or any folder, archive or link, and fails the job when it finds something that would run code by itself: git hooks, git settings that run commands, editor tasks, AI-assistant settings, install scripts, hidden payloads. It only reads files; nothing from the repository is run. It is listed on the GitHub Marketplace as [GitStrip check](https://github.com/marketplace/actions/gitstrip-check).

Useful for open source projects, where a pull request could add a VS Code task or git setting that runs on every contributor's machine; for job sites and coding-test platforms checking projects that recruiters upload; and for security teams checking a repository someone was sent.

- [Example workflow](#example-workflow)
- [Inputs](#inputs)
- [Outputs](#outputs)
- [What it does](#what-it-does)
- [Choosing a version](#choosing-a-version)
- [Other CI systems](#other-ci-systems)

## Example workflow

```yaml
name: GitStrip
on: [pull_request]
permissions:
  contents: read
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          persist-credentials: false
      - uses: GitStrip/gitstrip@v2
        with:
          fail-on: high
```

To leave out a folder of deliberate test samples (GitStrip's own repository has one):

```yaml
      - uses: GitStrip/gitstrip@v2
        with:
          skip: |
            TestFixtures
```

## Inputs

| Input | Default | What it does |
|---|---|---|
| `path` | `.` | The folder, archive or link to scan. |
| `fail-on` | `high` | Fail on findings at this risk or above: `caution`, `high` or `critical`. |
| `skip` | | Paths to leave out, one per line, such as a folder of deliberate test samples. |
| `version` | | GitStrip version to use, such as `2.4.0`. Defaults to the version the action was pinned to, or the latest release. |
| `scanner-path` | | Use this `gitstrip-scan` binary instead of downloading one (for testing). |

## Outputs

| Output | What it is |
|---|---|
| `findings` | Number of findings at or above `fail-on`. |
| `report` | Path to the JSON result. The format is described in [JSON output](command-line.md#json-output). |

## What it does

1. Downloads the Linux build of `gitstrip-scan` for the runner (x86-64 or ARM64) from the GitStrip release and checks it against the release's SHA-256 file. It installs `bsdtar` and `zip` if the runner lacks them. The action runs on Linux runners only (`runs-on: ubuntu-latest`).
2. Runs `gitstrip-scan <path> --json --no-record --fail-on <fail-on>`, with a `--skip` for each line of `skip`.
3. Adds an annotation on the affected file for each finding at or above `fail-on` (up to 50), and writes a table of every finding (up to 100) to the job summary, with a link to [What GitStrip checks](rules.md).
4. Fails the step if there was a finding at or above `fail-on`, or if the scan could not run.

Every string in the report comes from the repository being scanned, so the action escapes it before writing annotations or the summary: a crafted file name cannot inject a workflow command or Markdown. The scripts are in [`ci/`](../ci/) and the action itself in [`action.yml`](../action.yml).

## Choosing a version

- `uses: GitStrip/gitstrip@v2` runs the newest 2.x release: the `v2` tag moves with every release, and the scanner is the latest release's.
- `uses: GitStrip/gitstrip@v2.4.0` pins the action and downloads the scanner from that same release.
- The `version` input picks a scanner version on its own.

## Other CI systems

Running `gitstrip-scan --json --fail-on high` yourself gives the same result anywhere else. Download the Linux scanner as shown in [Command line](command-line.md#installing-it); exit status 1 means a finding at or above the `--fail-on` risk, and 2 an error.
