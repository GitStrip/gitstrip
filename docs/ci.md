# Checking repositories in CI

The GitStrip GitHub Action scans a checkout, or any folder, archive or link, and fails the job when it finds something that would run code by itself: git hooks, git settings that run commands, editor tasks, AI-assistant settings, install scripts, hidden payloads. It only reads files; nothing from the repository is run. It is listed on the GitHub Marketplace as [GitStrip check](https://github.com/marketplace/actions/gitstrip-check).

Useful for open source projects, where a pull request could add a VS Code task or git setting that runs on every contributor's machine; for job sites and coding-test platforms checking projects that recruiters upload; and for security teams checking a repository someone was sent.

- [Example workflow](#example-workflow)
- [Trusting a file: the allow list](#trusting-a-file-the-allow-list)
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

![The job summary for GitStrip's demo repository: three critical findings, each linked to its rule, and the allow-list lines to copy](media/screenshots/action-summary.png)

The [demo repository](https://github.com/GitStrip/gitstrip-demo) shows a real run on a harmless example project.

## Trusting a file: the allow list

Some projects rely on something GitStrip flags, such as an install script, a build wrapper or shared editor tasks. Once you have read it and trust it, add it to `.github/gitstrip-allow` in your repository:

```
# Read and trusted. If one of these changes, GitStrip flags it again.
scripts/postinstall.sh  sha256:3f9a1c0e…  # npm install scripts
.vscode                 sha256:b71e02d4…  # VS Code workspace settings
```

You don't write these lines by hand. When the check fails, the job summary has a **Trusting one of these** section with the line for each finding. Copy the ones you trust into the file.

To get the lines before you push, run [`gitstrip-scan`](command-line.md#installing-it) from the top of your repository (or the folder the workflow's `path:` names) with `--allow-lines`:

```
gitstrip-scan . --allow-lines --no-record
```

Under each finding it prints the line that would allow it, or why there is none. Copy what follows `allow:` into `.github/gitstrip-allow` and commit it with the file, so the first run already passes. With `--json`, the same line is in each finding's `allowLine`.

Each line holds a path and a fingerprint of its contents. For a file, that is its SHA-256 (the same as `shasum -a 256 <file>`). For a folder, it covers every file in it, with names, links and executable bits. For a link, it covers where the link points and the file it reaches. A finding that shows several files covers each of them: a Rust crate's `Cargo.toml` with its build script, Gradle build files together, the scripts an Xcode Run Script phase calls, the script a `postinstall` runs. An allowance lasts only as long as the contents stay exactly as you read them:

- If someone later changes the file, or adds a file to an allowed folder, the finding comes back and is marked **changed since it was allowed**. To pass again, the pull request has to update the allow file too, so reviewers see both changes together.
- Allowed findings still appear in the job summary under **Allowed by .github/gitstrip-allow**, and as notices on the files. Nothing disappears silently.
- Lines that no longer match anything (the file was deleted or isn't flagged any more) and lines that can't be read are listed, so the file stays tidy. A line that can't be read is ignored, which can only make the check stricter.

A line can name a rule instead of a fingerprint, such as `.vscode  rule:vscode`. That allows that kind of finding at that path *whatever it contains*. It's weaker, so keep it for things that change all the time; the IDs are in [What GitStrip checks](rules.md). Lines starting with `#` are comments, and a `# note` after a line is kept as a reminder of why.

Paths are relative to the scanned folder and must match exactly, letter for letter: `.vscode` allows the `.vscode` folder at the top, not `packages/app/.vscode`. When the scan has a single top folder that holds everything (as most archives do), a path may leave out that folder, and only that one. Inside a nested archive, the path starts with the archive chain as the summary shows it (`vendor/lib.zip ▸ hooks/pre-commit`).

Some findings can't be pinned by a fingerprint, because GitStrip can't read all of what they are about: a folder of more than 20,000 entries or 256 MB, a file it can't read, a link to a folder or to somewhere outside the project, and anything found only in git history or on another branch. The summary says so instead of giving a line. Such a finding can only be allowed with a `rule:` line. A file whose name holds line breaks, invisible characters, `▸`, odd spaces, or a part starting with `#`, `sha256:` or `rule:` can't be allowed at all: its line could be read back as something else. Rename it if you trust it.

The file is read a line at a time, as git shows it: only a line feed ends a line (CRLF files are fine). A line holding control or invisible characters, such as a stray carriage return or a direction mark, is ignored and listed, so a line can't hide an entry that looks like a comment in review.

Things to know:

- The allow list is read from the repository running the workflow (`$GITHUB_WORKSPACE`), never from a folder, archive or link being scanned. So a project you were sent can't allow its own hooks. The file must be a plain file: if it, or a folder on the way to it, is a link, or the path uses `..`, the step stops with an error.
- Anyone who can change your repository can change the allow file. On `pull_request`, a contributor's pull request could add both a file and its allow line, so review changes to `.github/gitstrip-allow` as closely as code. You can make that a rule with a [CODEOWNERS](https://docs.github.com/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners) entry for it.
- `skip` still exists, for whole folders you never want checked, such as deliberate test samples. Skipped findings are not listed anywhere. Prefer the allow list for anything else.
- Folder and link fingerprints are worked out differently from the next release after 2.5.1 (they now cover names, links and executable bits too), so lines for folders and links written by 2.5.x come back once as changed. Copy the new lines from the summary after reading the folder again. File fingerprints are unchanged.
- From the release after 2.5.3, a finding that shows several files (the editor build warning, and npm install scripts that run a file in the project) is fingerprinted from all of them, so its line comes back once as changed. A git history finding (`.git`) can no longer be pinned by fingerprint: what it reports depends on the files on disk as well as the git folder. Allow it with `.git  rule:git-history` if you must.
- Allow lists need GitStrip 2.5.0 or later. If the `version` input picks an older scanner and an allow file is in use, the step stops with an error rather than ignoring the file.

The command line reads the same file with `gitstrip-scan . --allow-file .github/gitstrip-allow`; `--allow-lines` prints the line for each finding.

## Inputs

| Input | Default | What it does |
|---|---|---|
| `path` | `.` | The folder, archive or link to scan. |
| `fail-on` | `high` | Fail on findings at this risk or above: `caution`, `high` or `critical`. |
| `skip` | | Paths to leave out, one per line, such as a folder of deliberate test samples. Findings under them are not checked or listed. |
| `allow-file` | `.github/gitstrip-allow` | The [allow list](#trusting-a-file-the-allow-list), read from this repository. It's fine for the default file not to exist; a file you name here must exist. `none` uses no allow list. |
| `version` | | GitStrip version to use, such as `2.4.0`. Defaults to the version the action was pinned to, or the latest release. |
| `scanner-path` | | Use this `gitstrip-scan` binary instead of downloading one (for testing). |

## Outputs

| Output | What it is |
|---|---|
| `findings` | Number of findings at or above `fail-on`. |
| `report` | Path to the JSON result. The format is described in [JSON output](command-line.md#json-output). |

## What it does

1. Downloads the Linux build of `gitstrip-scan` for the runner (x86-64 or ARM64) from the GitStrip release and checks it against the release's SHA-256 file. It installs `bsdtar` and `zip` if the runner lacks them. The action runs on Linux runners only (`runs-on: ubuntu-latest`).
2. Runs `gitstrip-scan <path> --json --no-record --fail-on <fail-on>`, with a `--skip` for each line of `skip` and `--allow-file` for the allow list, if there is one.
3. Adds an annotation on the affected file for each finding at or above `fail-on` (up to 50), and a notice for each allowed one. Writes a table of every finding (up to 100) to the job summary, with each finding linked to its page on [gitstrip.github.io/rules](https://gitstrip.github.io/rules/), the lines to add to the allow list, and what the allow list let through.
4. Fails the step if there was a finding at or above `fail-on`, or if the scan could not run.

Every string in the report comes from the repository being scanned, so the action escapes it before writing annotations or the summary: a crafted file name cannot inject a workflow command or Markdown. The scripts are in [`ci/`](../ci/) and the action itself in [`action.yml`](../action.yml).

## Choosing a version

- `uses: GitStrip/gitstrip@v2` runs the newest 2.x release: the `v2` tag moves with every release, and the scanner is the latest release's.
- `uses: GitStrip/gitstrip@v2.4.0` pins the action and downloads the scanner from that same release.
- The `version` input picks a scanner version on its own.

## Showing a badge

Projects that run the action can show its result in their README. GitHub makes a status badge for every workflow; it says **passing** or **failing** for the latest run on the branch and links to the runs, where the job summary lists what was found. Replace `OWNER/REPO` with your repository, and `gitstrip.yml` with your workflow's file name:

```markdown
[![GitStrip](https://github.com/OWNER/REPO/actions/workflows/gitstrip.yml/badge.svg?branch=main)](https://github.com/OWNER/REPO/actions/workflows/gitstrip.yml)
```

The badge is labelled with the workflow's `name:` (here `GitStrip`). To say a project is checked by GitStrip without showing a result, use a fixed badge:

```markdown
[![Checked by GitStrip](https://img.shields.io/badge/checked_by-GitStrip-c8322a)](https://gitstrip.github.io)
```

The [demo repository](https://github.com/GitStrip/gitstrip-demo) shows a live status badge (failing, on purpose).

## Other CI systems

Running `gitstrip-scan --json --fail-on high` yourself gives the same result anywhere else. Download the Linux scanner as shown in [Command line](command-line.md#installing-it); exit status 1 means a finding at or above the `--fail-on` risk, and 2 an error.
