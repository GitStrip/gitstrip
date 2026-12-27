import Foundation

/// How worried the user should be about a finding.
public enum RiskLevel: Int, Comparable, Sendable, CaseIterable, Codable {
    case info = 0
    case caution
    case high
    case critical

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .info: return loc("Info")
        case .caution: return loc("Caution")
        case .high: return loc("High risk")
        case .critical: return loc("Critical")
        }
    }
}

public enum FindingKind: String, Sendable, Equatable, Codable {
    /// A file inside a git directory's `hooks/` folder.
    case gitHook
    /// A file inside a folder that `core.hooksPath` points at.
    case customHooksPathHook
    /// A file in `.husky/`, `.githooks/` or a similar folder in the project.
    case projectHook
    /// A git config file that will be rebuilt or removed.
    case gitConfig
    /// A symbolic link inside a git folder, or a `.git` that is a link.
    case gitSymlink
    /// A `.git` pointer file or `commondir` that leads outside the archive.
    case gitLink
    /// Other git-folder files that change behaviour (alternates).
    case gitOther
    /// An archive inside the archive that could not be opened.
    case unreadableArchive
    /// Editor, AI assistant or tool configuration that is not needed to review code.
    case toolConfig
    /// Code that runs automatically but is part of the project (npm scripts). Shown only.
    case autoRun
    /// Something wrong with the archive itself (differential zip, name collisions). Shown only.
    case archiveWarning
    /// A file hiding code or active content: disguised programs, data after an image, PDF JavaScript,
    /// SVG scripts, Office macros, macOS runnable files. Removed by default.
    case suspiciousFile
    /// Project source code with high-confidence red flags. Shown only.
    case suspiciousSource
    /// Risky content on other branches, tags or stashes, or removed files git still tracks. Shown only.
    case gitHistory

    public var label: String {
        switch self {
        case .gitHook: return loc("Git hook")
        case .customHooksPathHook: return loc("Git hook (redirected folder)")
        case .projectHook: return loc("Project hook folder")
        case .gitConfig: return loc("Git config")
        case .gitSymlink: return loc("Link inside git folder")
        case .gitLink: return loc("Git link outside the archive")
        case .gitOther: return loc("Git folder file")
        case .unreadableArchive: return loc("Archive that cannot be opened")
        case .toolConfig: return loc("Editor / tool config")
        case .autoRun: return loc("Runs on install")
        case .archiveWarning: return loc("Archive warning")
        case .suspiciousFile: return loc("File hiding code")
        case .suspiciousSource: return loc("Suspicious source code")
        case .gitHistory: return loc("Git history")
        }
    }
}

/// Which list a finding belongs in.
public enum FindingCategory: String, Sendable, Codable {
    /// Git would run it. Removed by default.
    case git
    /// Not needed to review code; editors, AI assistants or tools may run it. Removed by default.
    case tooling
    /// Files that hide code or active content. Removed by default.
    case content
    /// Shown for the user to read; GitStrip does not change it.
    case readOnly
}

/// What stripping a finding does.
public enum StripAction: String, Sendable, Codable {
    /// Delete the file, folder or link.
    case delete
    /// Delete a link and put an empty real folder in its place (symlinked hooks folders).
    case replaceWithEmptyFolder
    /// Rewrite a git config file from the safe list.
    case rebuildConfig
    /// Nothing: shown only.
    case none
}

/// A suspicious pattern found in a finding's contents.
public struct Indicator: Sendable, Hashable, Identifiable, Codable {
    public var id: String { ruleID + ":" + title }
    public let ruleID: String
    public let title: String
    public let detail: String
    public let severity: RiskLevel
    /// 1-based line numbers in `Finding.content` where the pattern matched.
    public let lines: [Int]

    public init(ruleID: String, title: String, detail: String, severity: RiskLevel, lines: [Int]) {
        self.ruleID = ruleID
        self.title = title
        self.detail = detail
        self.severity = severity
        self.lines = lines
    }
}

public struct Finding: Identifiable, Sendable {
    public let id = UUID()
    public let kind: FindingKind
    /// The catalogue entry this finding belongs to (see `LoopholeCatalogue`).
    public let loopholeID: String
    public let action: StripAction
    /// The chain of archives this was found in, e.g. "project.zip ▸ vendor/lib.tar.gz". Empty for the top level.
    public var container: String = ""
    /// Path relative to the scanned root, for display.
    public let relativePath: String
    /// Where the file lives on disk (inside the extraction folder for archives).
    public let absolutePath: URL
    /// Hook name, config file or tool name.
    public let name: String
    /// The git directory this belongs to, relative to the root (empty when not applicable).
    public let repository: String
    /// When this code runs, in plain words.
    public let trigger: String
    /// A sentence or two about what this is.
    public let summary: String
    /// The contents, made safe for display (hidden characters made visible).
    public let content: String
    /// The content split into lines, for the code view. Worked out when asked for rather than stored,
    /// so a scan with thousands of findings doesn't hold every file's text twice.
    public var lines: [String] { content.components(separatedBy: "\n") }

    /// The most text a finding keeps for display (characters). Checks read the whole file before the
    /// finding is made; only the copy shown in the app, reports and evidence is cut. Without a limit a
    /// folder with tens of thousands of flagged files held gigabytes of text.
    public static let maxKeptContent = 256 * 1024
    public let isBinary: Bool
    public let isTruncated: Bool
    public let byteSize: Int
    public let isExecutable: Bool
    public let symlinkTarget: String?
    public let isKnownHook: Bool
    public let indicators: [Indicator]
    public let risk: RiskLevel
    /// SHA-256 of the file as found (empty for folders and links).
    public let sha256: String
    /// For a linked repository: the other branches GitStrip did not check (past its limit, or ones that
    /// could not be downloaded), so the person can check the one they were told to use.
    public var uncheckedBranches: [String] = []
    /// Other files whose contents are part of this finding (the build script beside a Cargo.toml, the
    /// script an install script runs): an allow-list fingerprint covers them too.
    public var relatedFiles: [URL] = []

    public var strippable: Bool { action != .none }
    public var loophole: Loophole { LoopholeCatalogue.get(loopholeID) }

    public var category: FindingCategory {
        guard strippable else { return .readOnly }
        switch kind {
        case .toolConfig: return .tooling
        case .suspiciousFile: return .content
        default: return .git
        }
    }

    public init(kind: FindingKind, loophole: String, action: StripAction, relativePath: String, absolutePath: URL,
                name: String, repository: String = "", trigger: String, summary: String, content: String,
                isBinary: Bool = false, isTruncated: Bool = false, byteSize: Int = 0, isExecutable: Bool = false,
                symlinkTarget: String? = nil, isKnownHook: Bool = false, indicators: [Indicator], risk: RiskLevel,
                sha256: String = "") {
        _ = LoopholeCatalogue.get(loophole)   // fail fast on an unknown id
        self.kind = kind
        self.loopholeID = loophole
        self.action = action
        self.relativePath = relativePath
        self.absolutePath = absolutePath
        self.name = name
        self.repository = repository
        self.trigger = trigger
        self.summary = summary
        // utf8.count is quick; only a long text needs the slower character count.
        let tooLong = content.utf8.count > Finding.maxKeptContent && content.count > Finding.maxKeptContent
        self.content = tooLong ? String(content.prefix(Finding.maxKeptContent)) : content
        self.isBinary = isBinary
        self.isTruncated = isTruncated || tooLong
        self.byteSize = byteSize
        self.isExecutable = isExecutable
        self.symlinkTarget = symlinkTarget
        self.isKnownHook = isKnownHook
        self.indicators = indicators
        self.risk = risk
        self.sha256 = sha256
    }

    /// Where it is, including any nested archive it came from.
    public var location: String { container.isEmpty ? relativePath : container + " ▸ " + relativePath }

    /// The highest severity flagged on each line, for highlighting.
    public var flaggedLines: [Int: RiskLevel] {
        var map: [Int: RiskLevel] = [:]
        for indicator in indicators {
            for line in indicator.lines {
                map[line] = max(map[line] ?? .info, indicator.severity)
            }
        }
        return map
    }
}

public struct ScanReport: Sendable {
    public init(root: URL, findings: [Finding], repositories: [String], gitDirectories: [URL],
                inertSamplePaths: [URL], nestedArchives: [String], scannedFileCount: Int) {
        self.root = root
        self.findings = findings
        self.repositories = repositories
        self.gitDirectories = gitDirectories
        self.inertSampleCount = inertSamplePaths.count
        self.inertSamplePaths = inertSamplePaths
        self.nestedArchives = nestedArchives
        self.scannedFileCount = scannedFileCount
    }

    public let root: URL
    public let findings: [Finding]
    /// Git directories found, relative to the root, for display.
    public let repositories: [String]
    /// Git directories found, on disk. Every one has its config rebuilt and hooks folder emptied when stripping.
    public let gitDirectories: [URL]
    /// `.sample` hook files: git never runs these, but they are removed too so hooks folders end up empty.
    public let inertSampleCount: Int
    public let inertSamplePaths: [URL]
    /// Archives found inside the archive (each one is opened and scanned too).
    public let nestedArchives: [String]
    public let scannedFileCount: Int

    public var strippable: [Finding] { findings.filter(\.strippable) }

    /// Whether gitstrip-scan exits with 1 when no --fail-on is given: anything to strip, or anything
    /// high-risk or critical, including what stripping can't remove (another branch, suspicious source),
    /// so a script that only reads the exit status never takes such a project for clean.
    public var failsByDefault: Bool { !strippable.isEmpty || findings.contains { $0.risk >= .high } }

    /// The same report with more findings (for example, what other branches of a linked repository hold).
    public func adding(_ more: [Finding]) -> ScanReport {
        guard !more.isEmpty else { return self }
        return ScanReport(root: root, findings: (findings + more).sorted(by: Scanner.order), repositories: repositories,
                          gitDirectories: gitDirectories, inertSamplePaths: inertSamplePaths,
                          nestedArchives: nestedArchives, scannedFileCount: scannedFileCount)
    }
    public var gitFindings: [Finding] { findings.filter { $0.category == .git } }
    public var toolingFindings: [Finding] { findings.filter { $0.category == .tooling } }
    public var contentFindings: [Finding] { findings.filter { $0.category == .content } }
    public var informational: [Finding] { findings.filter { $0.category == .readOnly } }
    /// Warnings about the archive itself (name collisions, zip differentials).
    public var warnings: [Finding] { findings.filter { $0.kind == .archiveWarning } }
    public var overallRisk: RiskLevel? { findings.map(\.risk).max() }
}
