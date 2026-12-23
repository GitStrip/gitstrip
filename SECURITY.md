# Security policy

GitStrip is a security tool, so a flaw in it matters more than most.

## Reporting a flaw in GitStrip

If you find a way for code in an archive, folder or link to run, survive stripping, or escape GitStrip's
checks, please report it privately rather than in a public issue: use GitHub's private vulnerability
reporting on this repository, or email the maintainers at the address on the GitStrip website.
Include the GitStrip version, macOS version and a description or a harmless proof of concept
(hooks that only print a message, like the ones in `TestFixtures/`).

We aim to reply within a week and to fix confirmed bypasses in the next release, credited to you
unless you prefer otherwise. Every confirmed bypass also gets a rule in `Sources/GitStripCore/Loopholes.swift`,
a fixture and a test (see CONTRIBUTING.md).

## Sharing malware samples

Never attach live malware to an issue or pull request. If a maintainer asks for a sample, export it
from GitStrip (Evidence ▸ Holding area ▸ Export Sample), which produces a zip encrypted with the
password `infected`, and send it privately.

## What GitStrip does not protect against

See [Limits](docs/how-it-works.md#limits) and the [residual risks](docs/rules.md#residual-risks) in the rule catalogue.
