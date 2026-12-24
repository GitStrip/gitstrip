import Foundation

/// The machine-readable scan result written by `gitstrip-scan --json`, read by the GitHub Action and
/// the editor extensions. Fields are only ever added, never renamed or removed: `schema` goes up if
/// that ever has to change.
public struct JSONReport: Codable, Sendable {
    public struct Item: Codable, Sendable {
        public let rule: String
        public let title: String
        public let kind: String
        public let risk: String
        /// "remove" (GitStrip strips it from a cleaned copy) or "warn" (it cannot be cleaned: read it).
        public let action: String
        /// Path inside the scanned folder or archive. Inside a nested archive, `container` names it.
        public let path: String
        public let container: String
        public let name: String
        public let trigger: String
        public let summary: String
        public let indicators: [Signal]
        /// The start of the file (text only), shown as text, never run.
        public let excerpt: String?
        /// What an allow list pins: the file's SHA-256, or a digest of a folder or link (see AllowList).
        public var fingerprint: String?
        /// The line to add to an allow list to trust this finding as it is now. Missing when it cannot
        /// be allowed by fingerprint; `allowNote` then says why.
        public var allowLine: String?
        public var allowNote: String?
        /// True when an allow list had this path with a fingerprint that no longer matches.
        public var changedSinceAllowed: Bool?
    }

    /// The allow list the scan used (`--allow-file`).
    public struct AllowSummary: Codable, Sendable {
        public let file: String
        public let entries: Int
        /// Entries that matched nothing, as written ("path  pin"), with their line numbers.
        public let unused: [String]
        /// Lines that could not be read.
        public let problems: [String]
    }

    public struct Signal: Codable, Sendable {
        public let rule: String
        public let title: String
        public let risk: String
        public let lines: [Int]
    }

    public var schema = 1
    public let tool: String
    public let version: String
    public let target: String
    public let scannedFiles: Int
    public let repositories: [String]
    public let nestedArchives: [String]
    public let counts: [String: Int]
    public let findings: [Item]
    /// Findings an allow list let through; not in `findings` or `counts`.
    public var allowed: [Item]?
    public var allowList: AllowSummary?

    /// Risk names used in the JSON and accepted by `--fail-on`.
    public static func name(_ risk: RiskLevel) -> String {
        switch risk {
        case .info: return "info"
        case .caution: return "caution"
        case .high: return "high"
        case .critical: return "critical"
        }
    }

    public static func risk(named name: String) -> RiskLevel? {
        RiskLevel.allCases.first { self.name($0) == name.lowercased() }
    }

    /// With `allow`, `findings` are the ones the allow list kept and `allowed` the ones it let through.
    public init(report: ScanReport, target: String, findings: [Finding]? = nil,
                allow: AllowList.Outcome? = nil, allowList: AllowList? = nil, allowFile: String? = nil) {
        let findings = findings ?? allow?.kept ?? report.findings
        tool = "gitstrip-scan"
        version = GitStripInfo.version
        self.target = target
        scannedFiles = report.scannedFileCount
        repositories = report.repositories
        nestedArchives = report.nestedArchives
        var counts: [String: Int] = [:]
        for risk in RiskLevel.allCases { counts[JSONReport.name(risk)] = 0 }
        for f in findings { counts[JSONReport.name(f.risk), default: 0] += 1 }
        counts["remove"] = findings.filter(\.strippable).count
        counts["warn"] = findings.filter { !$0.strippable }.count
        self.counts = counts
        func item(_ f: Finding) -> Item {
            var item = Item(rule: f.loopholeID, title: f.loophole.title, kind: f.kind.rawValue, risk: JSONReport.name(f.risk),
                            action: f.strippable ? "remove" : "warn", path: f.relativePath, container: f.container,
                            name: f.name, trigger: f.trigger, summary: f.summary,
                            indicators: f.indicators.map { Signal(rule: $0.ruleID, title: $0.title, risk: JSONReport.name($0.severity), lines: $0.lines) },
                            excerpt: f.isBinary || f.content.isEmpty ? nil : String(f.content.prefix(4000)))
            let print = allow?.fingerprints[f.id] ?? AllowList.fingerprint(of: f)
            item.fingerprint = print
            item.allowLine = AllowList.line(for: f, fingerprint: print)
            item.allowNote = AllowList.note(for: f, fingerprint: print)
            if allow?.changed.contains(f.id) == true { item.changedSinceAllowed = true }
            return item
        }
        self.findings = findings.map(item)
        if let allow {
            allowed = allow.allowed.map(item)
        }
        if let allowList, let allowFile {
            self.allowList = AllowSummary(file: allowFile, entries: allowList.entries.count,
                                          unused: (allow?.unused ?? []).map { "line \($0.line): \($0.path)" },
                                          problems: allowList.problems)
        }
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data("{}".utf8), as: UTF8.self)
    }

    /// Whether a finding is under one of the skipped paths (for a finding in a nested archive, whether
    /// that archive is). A skipped path matches whole path components, at the top of the scan or just below its single top folder (`topFolder`, an
    /// archive's wrapping folder; a folder scan of a repository has none, so `fixtures` does not also
    /// skip `packages/app/fixtures`).
    public static func isSkipped(_ finding: Finding, by skips: [String], topFolder: String? = nil) -> Bool {
        guard !skips.isEmpty else { return false }
        // Inside a nested archive, where the outermost archive sits is what counts: a skipped
        // "samples" must not also hide "samples/…" inside an archive anywhere else in the project.
        let path = finding.container.isEmpty ? finding.relativePath
            : String(finding.container.components(separatedBy: " ▸ ").first ?? finding.container)
        var paths = [path]
        if let topFolder, !topFolder.isEmpty, path.hasPrefix(topFolder + "/") { paths.append(String(path.dropFirst(topFolder.count + 1))) }
        return skips.contains { raw in
            var skip = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            while skip.hasPrefix("./") { skip.removeFirst(2) }
            guard !skip.isEmpty else { return false }
            return paths.contains { $0 == skip || $0.hasPrefix(skip + "/") }
        }
    }
}
