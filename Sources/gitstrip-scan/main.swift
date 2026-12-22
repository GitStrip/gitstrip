import Foundation
import GitStripCore

// gitstrip-scan <archive-or-folder> [--strip-to <output-archive>] [--report <file.pdf>] [--notes <text>] [--quiet]
// gitstrip-scan --list-rules
// gitstrip-scan --list-records | --record-pdf <record-id> <file.pdf>
//
// Scans an archive (and every archive inside it) or a folder. With --strip-to, writes a cleaned copy
// and verifies it by opening it again from scratch. With --report, writes a PDF evidence report.
// Each scan of an archive is also kept as an evidence record for 7 days (90 days by default; see README).
// Exit status: 0 nothing strippable found (or verified clean), 1 something found, 2 error.

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: gitstrip-scan <archive-or-folder-or-link> [--ref <branch>] [--strip-to <output-archive>] [--report <file.pdf>] [--notes <text>] [--quiet]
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
while let arg = args.first {
    args.removeFirst()
    func value() -> String { guard let v = args.first else { usage() }; args.removeFirst(); return v }
    switch arg {
    case "--strip-to": stripTo = URL(fileURLWithPath: value())
    case "--report": reportTo = URL(fileURLWithPath: value())
    case "--notes": notes = value()
    case "--quiet": quiet = true
    case "--ref": ref = value()
    default: usage()
    }
}

func printReport(_ report: ScanReport) {
    print("Scanned \(report.scannedFileCount) files in \(report.repositories.count) git folder(s), \(report.nestedArchives.count) nested archive(s).")
    for nested in report.nestedArchives { print("  nested: \(nested)") }
    print("Inactive .sample hooks: \(report.inertSampleCount)")
    if report.findings.isEmpty { print("No hooks or auto-run code found.") }
    for f in report.findings {
        let action = f.strippable ? "STRIP" : "WARN "
        print("[\(action)] [\(f.risk.label.uppercased())] \(f.loopholeID): \(f.location)")
        if !quiet {
            for i in f.indicators {
                let lines = i.lines.prefix(8).map(String.init).joined(separator: ",")
                print("      - \(i.severity.label): \(i.title)\(lines.isEmpty ? "" : " [lines \(lines)]")")
            }
        }
    }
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
    defer { workspace.cleanUp() }
    var report = try workspace.scanAll()
    if let target, target.host != .direct {
        // The scam often hinges on another branch ("now git checkout docs"), so check them all.
        print("Checking the repository's other branches…")
        report = report.adding(await RemoteFetch.otherBranchFindings(target, progress: { if !quiet { print("  \($0)") } }))
    }
    printReport(report)

    let store = EvidenceStore()
    var record = EvidenceRecord(workspace: workspace, report: report)
    record.notes = notes
    record.fetchedFrom = target?.original.absoluteString
    record.fetchedRef = target?.ref
    var exitCode: Int32 = report.strippable.isEmpty ? 0 : 1

    if let output = stripTo {
        guard workspace.isArchive else {
            FileHandle.standardError.write(Data("--strip-to needs an archive as input.\n".utf8))
            exit(2)
        }
        let result = try workspace.strip(report.strippable, report: report)
        try workspace.writeCleanedArchive(to: output)
        print("\nRemoved \(result.removed.count) item(s):")
        if !quiet { result.removed.forEach { print("  - \($0)") } }
        result.notes.forEach { print("  note: \($0)") }

        // Verify by opening the written file from scratch.
        let check = try Workspace(source: output)
        defer { check.cleanUp() }
        let after = try check.scanAll()
        print("\nVerification of \(output.lastPathComponent): \(after.strippable.count) strippable item(s), \(after.inertSampleCount) .sample file(s) remain.")
        for f in after.strippable { print("  REMAINING: \(f.loopholeID): \(f.location)") }
        record.outcome = .init(cleanedCopy: output.path, removed: result.removed, kept: [],
                               verifiedClean: after.strippable.isEmpty, completedAt: Date())
        exitCode = after.strippable.isEmpty ? 0 : 1
    }

    if workspace.isArchive {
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
    exit(exitCode)
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(2)
}
