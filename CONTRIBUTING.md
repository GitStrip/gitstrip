# Contributing to GitStrip

> This file describes how to add a new detection rule. Rename it to CONTRIBUTORS.md if you prefer that name — nothing depends on it.

Scammers keep finding new places to hide code. GitStrip's job is to know about more of them than they do, so new rules are the most useful contribution. Every rule follows the same five steps, and the build will tell you if you skip one.

## The two kinds of rule

| | Where | What it does |
|---|---|---|
| **Loophole** | `Sources/GitStripCore/Loopholes.swift` | A *way code can run or hide* — a file, folder, setting or archive trick. Every finding belongs to exactly one loophole, which decides how it is described and grouped. Most new rules are loopholes. |
| **Content rule** | `Sources/GitStripCore/Heuristics.swift` | A *pattern in text* (for example "pipes a download into a shell"). Content rules only affect the risk rating and the highlighted lines; they never decide whether something is removed. |

## Adding a loophole

### 1. Describe it in the catalogue

Add an entry to `LoopholeCatalogue.all` in `Loopholes.swift`:

```swift
Loophole(id: "my-new-trick", group: .tooling,
         title: "Short name people will recognise",
         risk: "What an attacker can do with it, in plain English, for someone who is not a security expert.",
         handling: .removed,
         handlingDetail: "Exactly what GitStrip does about it.",
         severity: .high),
```

- `id` is permanent, lower-case and hyphenated. It appears in the rule reference (`docs/rules.md`), the CLI output, evidence records and PDF reports.
- `group` is one of `.git`, `.archive`, `.tooling`, `.content` or `.residual`.
- `handling`:
  - `.removed`: stripped by default
  - `.rebuilt`: rewritten from a safe list
  - `.refused`: GitStrip will not open it
  - `.warned`: shown but not changed
  - `.notCovered`: a known gap; say so honestly
- `severity` is the baseline rating before content rules adjust it.

Your rule's findings also decide whether an archive counts as **malicious** — moved to the holding area and the report form offered. That happens when any finding rated high or critical would be stripped, for any live git hook, or for archive warnings (`Quarantine.isMalicious` in `Quarantine.swift`). Pick `severity` with that in mind: do not rate something high just to be safe if ordinary projects contain it.

Prefer `.removed` whenever a code review does not need the thing. Use `.warned` only when removing it would break the project for someone reading it (for example `package.json`).

### 2. Detect it

Pick the detector that matches the kind of thing you are looking for:

| Looking for… | Change |
|---|---|
| A file or folder with a recognisable name (editor, AI, tool settings) | Add a `ToolRule` to `ToolRules.all` in `ToolRules.swift`. Nothing else is needed: the scanner, stripping and UI pick it up. |
| Something inside a git folder | `scanGitDirectory` in `Scanner.swift` |
| A git config setting | Usually nothing — the safe list in `GitConfig.isSafe` already drops anything not explicitly allowed. Add an explanation to `GitConfig.explain` so the UI says why it is dangerous. Only extend `isSafe` for settings that provably cannot run code. |
| Code hidden in a file's contents | `ContentInspector.inspectHits` in `ContentInspector.swift`. Return a `Hit` with your loophole id. |
| An archive trick | `Workspace.preflight` in `Workspace.swift` (or `ZipStructure.swift` for zip internals) |

Every finding is created with `Finding(kind:loophole:action:…)`. The initialiser checks that the loophole id exists, so a typo crashes in tests instead of shipping. Choose the `action`:

- `.delete`
- `.replaceWithEmptyFolder` (for links that must become git's default empty folder)
- `.rebuildConfig`
- `.none` (warning only)

Ground rules for detectors:

- **Never run, open, render or import anything from the archive.** Read bytes only.
- **Never follow symbolic links.** Report them instead. Use the existing helpers (`readPrefix`, `files(in:)`), which already refuse links.
- **Default to deny.** If you cannot be sure something is harmless, flag it.
- Keep it fast: GitStrip scans every file, so avoid reading whole large files when a prefix will do.

### 3. Add a harmless fixture

Add or extend a fixture in `Scripts/make_fixtures.py`. Fixtures must be **completely harmless**:

- Any hook or script must exit on its first command and print a `[gitstrip fixture] … ran and did nothing` marker, so a real-git test can see whether it ran.
- Domains use the reserved `.invalid` TLD. IP addresses come from the documentation ranges (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24).
- "Payloads" are text that looks plausible but does nothing. Never include real malware, real indicators, or anything that could run.

Then run `python3 -I Scripts/make_fixtures.py` and describe the fixture in `TestFixtures/README.md`.

### 4. Write a regression test

Add a test to `Tests/GitStripCoreTests/GitStripCoreTests.swift` that builds the smallest example of the trick in a temporary folder and asserts:

- that the right loophole id is reported;
- for a strippable rule, that after a strip round trip (`stripRoundTrip`) nothing strippable is left;
- that an ordinary, innocent example of a similar file is **not** flagged. False positives teach people to click "Keep".

`testFixturesStripClean` also checks every fixture automatically.

### 5. Regenerate the rule reference

```sh
Scripts/update-readme-rules.sh
swift test
```

The script rewrites the tables between the `RULES` markers in [`docs/rules.md`](docs/rules.md) from the catalogue. `testEveryFindingUsesACatalogueEntryAndReadmeDocumentsAll` fails if `docs/rules.md` is missing any loophole or content rule, so the docs cannot drift.

If the new rule closes a bypass that worked against an earlier version, add a row to [Bypasses found and fixed](docs/bypasses.md) as well.

## Adding a content rule

Add a `Rule` to `Heuristics.rules` with an `id`, `title`, `detail` (what it means, for a non-expert), `severity` and regular-expression `patterns`. Test it against both a malicious-looking line and a normal line that shares words with it, run `Scripts/update-readme-rules.sh`, then `swift test`.

## Adding a Mac-check indicator

`Sources/GitStripCore/MacCheck.swift` lists file paths, launch-agent names, app names, process markers and ports left by fake-interview malware. Add an indicator only with a public source from a reputable researcher (add it to `MacCheck.sources`), and only if it is specific enough not to match ordinary software on a developer's Mac. Use `.known` for vendor-documented artefacts and `.review` for anything that could belong to legitimate software. Add it to `testMacCheckFindsPlantedTracesInAFakeHome` if it can be planted in a fake home folder.

## Updating contacts and takedown pages

Police and fraud services (`ReportingContacts.swift`) and takedown pages (`Takedown.swift`) change. Link to the official page in your pull request, run `Scripts/check-contacts.sh`, and update the `checked` date of the file you changed.

## The published rule list

`rules.json` is generated from the catalogue and the content rules by `Scripts/update-readme-rules.sh`, together with the tables in `docs/rules.md`. Never edit it by hand; regenerate it whenever you change a rule.

## Checking your change against real git

The unit tests check what GitStrip *reports*. For anything git-related, also check what git *does*:

1. Extract a fixture into an empty scratch folder.
2. Run a battery of everyday commands with `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null`: status, add, commit, checkout of every branch, merge, rebase, gc.
3. Count the `[gitstrip fixture]` markers on stderr.

The original should print markers. The output of `gitstrip-scan fixture --strip-to clean.zip` must print none.

## Style

- British English in code comments, docs and UI text (colour, organise, licence as a noun).
- UI and rule text is written for someone who has just been scammed, not for a security engineer: say what happens and what to do, in plain words.
