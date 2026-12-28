import Foundation
import GitStripCore

// gitstrip-scan <archive-or-folder> [--strip-to <output-archive>] [--report <file.pdf>] [--notes <text>] [--quiet]
// gitstrip-scan --list-rules
// gitstrip-scan --list-records | --record-pdf <record-id> <file.pdf>
//
// Scans an archive (and every archive inside it) or a folder. With --strip-to, writes a cleaned copy
// and verifies it by opening it again from scratch. With --report, writes a PDF evidence report.
// Each scan of an archive is also kept as an evidence record for 7 days (90 days by default; see README).
// --json prints a machine-readable result (JSONReport) on standard output and everything else on
// standard error; --fail-on, --skip, --allow-file and --no-record are for CI and editor extensions.
// --allow-file reads a list of findings the project trusts (see AllowList); --allow-lines prints the
// line that would allow each finding.
// Exit status: 0 nothing strippable found (or verified clean), 1 something found, 2 error.
// With --fail-on <risk>, 1 means a finding at that risk or above (strippable or not).

// The scanner's output stays in English, including finding texts from GitStripCore, so scripts,
// the GitHub Action and the editor extensions always read the same words.
Localisation.isEnabled = false

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: gitstrip-scan <archive-or-folder-or-link> [--ref <branch>] [--strip-to <output-archive>] [--report <file.pdf>] [--notes <text>] [--quiet]
                         [--json] [--fail-on caution|high|critical] [--skip <path>]... [--allow-file <file>] [--allow-lines] [--no-record]
           gitstrip-scan --list-rules | --list-rules-json
           gitstrip-scan --list-records
           gitstrip-scan --record-pdf <record-id> <file.pdf>
           gitstrip-scan --check-mac
           gitstrip-scan --sandbox <cleaned-archive-or-folder> [--runtime appleContainer|docker|podman]

    """.utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
if args == ["--list-rules-json"] {
    print(RulesDocument.json(), terminator: "")
    exit(0)
}
if args == ["--list-rules"] {
    print(RulesDocument.markdown())
    exit(0)
}
// Evidence records kept by the app or earlier scans.
if args == ["--list-records"] {
    for r in EvidenceStore().all() {
        print("\(r.id)  \(r.createdAt)  \(r.flaggedMalicious ? "MALICIOUS" : "         ")  \(r.findings.count) finding(s)  \(r.source.name)")
    }
    exit(0)
}
if args.count == 3, args[0] == "--record-pdf" {
    let store = EvidenceStore()
    guard let record = store.load(args[1]) else {
        FileHandle.standardError.write(Data("No evidence record \(args[1]). Use --list-records.\n".utf8))
        exit(2)
    }
    let out = URL(fileURLWithPath: args[2])
    #if canImport(AppKit)
    try PDFReport.render(record, screenshots: store.screenshotLoader(for: record.id)).write(to: out)
    print("PDF report written to \(out.path)")
    #else
    try EvidenceStore.encoder.encode(record).write(to: out.deletingPathExtension().appendingPathExtension("json"))
    print("PDF reports need macOS; the record was written as JSON instead.")
    #endif
    exit(0)
}
// Read-only check of this Mac for traces of fake-interview malware.
if args == ["--check-mac"] {
    let result = MacCheck.run()
    for item in result.items {
        print("[\(item.level.label)] \(item.title)\n    \(item.detail)\(item.path.map { "\n    \($0)" } ?? "")")
    }
    print("\n\(result.summary)")
    exit(result.worst == .known ? 1 : 0)
}
// Prepares a sandbox copy and start script for a cleaned project (nothing is run).
if args.count >= 2, args[0] == "--sandbox" {
    let installed = Sandbox.detect()
    let wanted = args.count >= 4 && args[2] == "--runtime" ? args[3] : nil
    guard let runtime = installed.first(where: { wanted == nil || $0.runtime.rawValue == wanted }) else {
        FileHandle.standardError.write(Data("No container tool found (Apple container, Docker or Podman).\n".utf8))
        exit(2)
    }
    let cleaned = URL(fileURLWithPath: args[1])
    let prepared = try Sandbox.prepare(cleaned: cleaned, name: cleaned.deletingPathExtension().lastPathComponent,
                                       installed: runtime, options: Sandbox.Options())
    print("Sandbox folder: \(prepared.folder.path)")
    print("Start script:   \(prepared.script.path)")
    print("Command: \(prepared.command.joined(separator: " "))")
    exit(0)
}
guard let input = args.first, !input.hasPrefix("-") else { usage() }
args.removeFirst()
var stripTo: URL?
var reportTo: URL?
var notes = ""
var quiet = false
var ref: String?
var json = false
var failOn: RiskLevel?
var skips: [String] = []
var keepRecord = true
var allowFile: String?
var allowLines = false
while let arg = args.first {
    args.removeFirst()
    func value() -> String { guard let v = args.first else { usage() }; args.removeFirst(); return v }
    switch arg {
    case "--strip-to": stripTo = URL(fileURLWithPath: value())
    case "--report": reportTo = URL(fileURLWithPath: value())
    case "--notes": notes = value()
    case "--quiet": quiet = true
    case "--ref": ref = value()
    case "--json": json = true
    case "--fail-on":
        guard let level = JSONReport.risk(named: value()), level != .info else { usage() }
        failOn = level
    case "--skip": skips.append(value())
    case "--allow-file": allowFile = value()
    case "--allow-lines": allowLines = true
    case "--no-record": keepRecord = false
    default: usage()
    }
}

/// Progress and the readable report. With --json they go to standard error, so standard output is only JSON.
let jsonOutput = CommandLine.arguments.contains("--json")
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    let text = items.map { "\($0)" }.joined(separator: separator) + terminator
    if jsonOutput { FileHandle.standardError.write(Data(text.utf8)) } else { Swift.print(text, terminator: "") }
}

var allowOutcome: AllowList.Outcome?

/// A name from the scanned project, made safe to print: control and invisible characters are shown
/// as \u{…}, so a file name cannot start a new line in a CI log (where a line starting "::" is a
/// workflow command) or send escape sequences to a terminal.
func shown(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
            out += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
        default:
            out.unicodeScalars.append(scalar)
        }
    }
    return out
}

func printReport(_ report: ScanReport) {
    print("Scanned \(report.scannedFileCount) files in \(report.repositories.count) git folder(s), \(report.nestedArchives.count) nested archive(s).")
    for nested in report.nestedArchives { print("  nested: \(shown(nested))") }
    print("Inactive .sample hooks: \(report.inertSampleCount)")
    if report.findings.isEmpty { print("No hooks or auto-run code found.") }
    for f in report.findings {
        let action = f.strippable ? "STRIP" : "WARN "
        let changed = allowOutcome?.changed.contains(f.id) == true ? "  (changed since it was allowed)" : ""
        print("[\(action)] [\(f.risk.label.uppercased())] \(f.loopholeID): \(shown(f.location))\(changed)")
        if !quiet {
            for i in f.indicators {
                let lines = i.lines.prefix(8).map(String.init).joined(separator: ",")
                print("      - \(i.severity.label): \(shown(i.title))\(lines.isEmpty ? "" : " [lines \(lines)]")")
            }
        }
        if allowLines || allowOutcome != nil {
            let print_ = allowOutcome?.fingerprints[f.id] ?? AllowList.fingerprint(of: f)
            if let line = AllowList.line(for: f, fingerprint: print_) {
                print("      allow: \(line)")
            } else if let note = AllowList.note(for: f, fingerprint: print_) {
                print("      allow: (none) \(note)")
            }
        }
    }
}

/// Ends the scan. `exit` skips `defer`, so the scan's temporary copies are deleted here; before 2.5.11
/// every finished scan left its copy of the project behind.
func finish(_ status: Int32) -> Never {
    Housekeeping.abandonAll()
    exit(status)
}

/// Ctrl+C (or being told to stop) ends the scan tidily: helper programs are stopped and temporary
/// copies deleted, instead of being left behind.
var stopSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM, SIGHUP] {
    // A handler that does nothing, not SIG_IGN: ignored signals stay ignored in the tools a scan starts,
    // which would then no longer stop when the scan tells them to. The source below does the work.
    signal(sig) { _ in }
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
    source.setEventHandler {
        Housekeeping.abandonAll()
        FileHandle.standardError.write(Data("\nScan stopped; its temporary files were removed.\n".utf8))
        _exit(sig == SIGINT ? 130 : 128 + sig)
    }
    source.resume()
    stopSources.append(source)
}

/// While the scan runs, a line every 15 seconds says how long it has taken and what it is doing, so a
/// slow scan never looks stuck.
let heartbeat = DispatchSource.makeTimerSource(queue: .global())
let scanStarted = Date()
heartbeat.schedule(deadline: .now() + 15, repeating: 15)
heartbeat.setEventHandler {
    func duration(_ seconds: Int) -> String {
        seconds >= 60 ? "\(seconds / 60)m \(String(format: "%02d", seconds % 60))s" : "\(seconds)s"
    }
    let now = Date()
    var line = "  still working, \(duration(Int(now.timeIntervalSince(scanStarted)))) so far"
    let steps = ScanActivity.current
    // The step started last is the most specific (one archive inside the folder being opened).
    if let latest = steps.last {
        line += ": \(shown(latest.text))"
        let running = Int(now.timeIntervalSince(latest.started))
        if running >= 15 { line += " (for \(duration(running)))" }
        if steps.count > 1 { line += ", and \(steps.count - 1) other step\(steps.count == 2 ? "" : "s")" }
    }
    FileHandle.standardError.write(Data((line + "\n").utf8))
}
heartbeat.resume()
if isatty(STDERR_FILENO) != 0 {
    FileHandle.standardError.write(Data("Scanning \(shown(input))… (press Ctrl+C to stop)\n".utf8))
}

do {
    // A link (repository or direct download) is downloaded into a private folder first; nothing is cloned.
    var source = URL(fileURLWithPath: input)
    var target: RemoteFetch.Target?
    if input.hasPrefix("http://") || input.hasPrefix("https://") || input.hasPrefix("git@") {
        let t = try RemoteFetch.target(for: input, ref: ref)
        print("Downloading \(t.download.absoluteString)…")
        source = try await RemoteFetch.download(t)
        target = t
    }
    defer { if target != nil { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) } }
    let workspace = try Workspace(source: source)
    workspace.makesCleanCopy = stripTo != nil
    defer { workspace.cleanUp() }
    var report = try workspace.scanAll()
    // Allow entries and skips may leave out an archive's single top folder, and only that folder.
    let topFolder = workspace.topFolder
    if let target, target.host != .direct {
        // The scam often hinges on another branch ("now git checkout docs"), so check them all.
        print("Checking the repository's other branches…")
        let showProgress = !quiet
        report = report.adding(await RemoteFetch.otherBranchFindings(target, progress: { message in
            if showProgress { FileHandle.standardError.write(Data("  \(message)\n".utf8)) }
        }))
    }
    if !skips.isEmpty {
        let kept = report.findings.filter { !JSONReport.isSkipped($0, by: skips, topFolder: topFolder) }
        if kept.count != report.findings.count { print("Skipped \(report.findings.count - kept.count) finding(s) under: \(skips.joined(separator: ", "))") }
        report = ScanReport(root: report.root, findings: kept, repositories: report.repositories, gitDirectories: report.gitDirectories,
                            inertSamplePaths: report.inertSamplePaths, nestedArchives: report.nestedArchives, scannedFileCount: report.scannedFileCount)
    }
    var allowList: AllowList?
    if let allowFile {
        let list: AllowList
        do { list = try AllowList.load(URL(fileURLWithPath: allowFile)) } catch {
            FileHandle.standardError.write(Data("error: could not read the allow file \(allowFile): \(error.localizedDescription)\n".utf8))
            finish(2)
        }
        for problem in list.problems { FileHandle.standardError.write(Data("warning: \(allowFile) \(problem)\n".utf8)) }
        let outcome = list.apply(to: report.findings, topFolder: topFolder)
        print("Allowed \(outcome.allowed.count) finding(s) by \(allowFile).")
        for f in outcome.allowed { print("  allowed: \(f.loopholeID): \(shown(f.location))") }
        for entry in outcome.unused { print("  unused: line \(entry.line): \(shown(entry.path)) matched nothing") }
        report = ScanReport(root: report.root, findings: outcome.kept, repositories: report.repositories, gitDirectories: report.gitDirectories,
                            inertSamplePaths: report.inertSamplePaths, nestedArchives: report.nestedArchives, scannedFileCount: report.scannedFileCount)
        allowOutcome = outcome
        allowList = list
    }
    printReport(report)
    if json {
        Swift.print(JSONReport(report: report, target: input, allow: allowOutcome, allowList: allowList, allowFile: allowFile).encoded())
    }

    let store = EvidenceStore()
    var record = EvidenceRecord(workspace: workspace, report: report)
    record.notes = notes
    record.fetchedFrom = target?.original.absoluteString
    record.fetchedRef = target?.ref
    var exitCode: Int32 = report.failsByDefault ? 1 : 0
    if let failOn { exitCode = report.findings.contains { $0.risk >= failOn } ? 1 : 0 }

    if let output = stripTo {
        guard workspace.isArchive else {
            FileHandle.standardError.write(Data("--strip-to needs an archive as input.\n".utf8))
            finish(2)
        }
        let result = try workspace.strip(report.strippable, report: report)
        try workspace.writeCleanedArchive(to: output)
        print("\nRemoved \(result.removed.count) item(s):")
        if !quiet { result.removed.forEach { print("  - \(shown($0))") } }
        result.notes.forEach { print("  note: \($0)") }

        // Verify by opening the written file from scratch.
        let check = try Workspace(source: output)
        defer { check.cleanUp() }
        let after = try check.scanAll()
        print("\nVerification of \(output.lastPathComponent): \(after.strippable.count) strippable item(s), \(after.inertSampleCount) .sample file(s) remain.")
        for f in after.strippable { print("  REMAINING: \(f.loopholeID): \(shown(f.location))") }
        record.outcome = .init(cleanedCopy: output.path, removed: result.removed, kept: [],
                               verifiedClean: after.strippable.isEmpty, completedAt: Date())
        // What stripping leaves behind still counts: the cleaned copy's own findings, and serious ones
        // stripping can't remove.
        if failOn == nil {
            let leftBehind = report.findings.contains { !$0.strippable && $0.risk >= .high }
            exitCode = after.strippable.isEmpty && !leftBehind ? 0 : 1
        }
    }

    if workspace.isArchive && keepRecord {
        try store.save(record)
        print("\nEvidence record \(record.id) kept until \(record.expiresAt.map { "\($0)" } ?? "deleted by you") in \(store.directory.path)")
    }
    if let reportTo {
        #if canImport(AppKit)
        try PDFReport.render(record, screenshots: store.screenshotLoader(for: record.id)).write(to: reportTo)
        print("PDF report written to \(reportTo.path)")
        #else
        FileHandle.standardError.write(Data("PDF reports need macOS.\n".utf8))
        #endif
    }
    finish(exitCode)
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    finish(2)
}
