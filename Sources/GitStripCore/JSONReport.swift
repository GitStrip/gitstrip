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

    public init(report: ScanReport, target: String, findings: [Finding]? = nil) {
        let findings = findings ?? report.findings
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
        self.findings = findings.map { f in
            Item(rule: f.loopholeID, title: f.loophole.title, kind: f.kind.rawValue, risk: JSONReport.name(f.risk),
                 action: f.strippable ? "remove" : "warn", path: f.relativePath, container: f.container,
                 name: f.name, trigger: f.trigger, summary: f.summary,
                 indicators: f.indicators.map { Signal(rule: $0.ruleID, title: $0.title, risk: JSONReport.name($0.severity), lines: $0.lines) },
                 excerpt: f.isBinary || f.content.isEmpty ? nil : String(f.content.prefix(4000)))
        }
    }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data("{}".utf8), as: UTF8.self)
    }

    /// Whether a finding is under one of the skipped paths. A skipped path matches whole path
    /// components, at the top of the scan or just below its single top folder.
    public static func isSkipped(_ finding: Finding, by skips: [String]) -> Bool {
        guard !skips.isEmpty else { return false }
        let path = finding.relativePath
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        let withoutTop = parts.dropFirst().joined(separator: "/")
        return skips.contains { raw in
            let skip = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")).replacingOccurrences(of: "./", with: "")
            guard !skip.isEmpty else { return false }
            return [path, withoutTop].contains { $0 == skip || $0.hasPrefix(skip + "/") }
        }
    }
}
