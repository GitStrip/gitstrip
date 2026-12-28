#if canImport(AppKit)
import AppKit
#endif
import Foundation

public enum GitStripInfo {
    public static let version = "2.5.11"
    /// One line saying what GitStrip is, printed at the top of every PDF report.
    public static var tagline: String { loc("A free Mac app that finds hidden git hooks and other auto-run code in downloaded projects — before you open them.") }
    /// Where people can get GitStrip. PLACEHOLDER: replace with the real download page before release.
    public static let homepage = "https://github.com/GitStrip/gitstrip"
}

/// Everything GitStrip learnt about one archive, kept (90 days by default, see Retention) so it can
/// go into a police or fraud report. Malicious code is stored only as text inside JSON — never as a file of its own,
/// never with an executable bit — and the PDF report prints it as text.
public struct EvidenceRecord: Codable, Sendable, Identifiable {
    public struct Source: Codable, Sendable {
        public let name: String
        public let path: String
        public let isArchive: Bool
        public let byteSize: Int64
        public let modified: Date?
        public let digests: FileDigests?
    }

    public struct NestedArchive: Codable, Sendable {
        public let chain: String
        public let digests: FileDigests?
        public let entryCount: Int
    }

    public struct EvidenceIndicator: Codable, Sendable {
        public let title: String
        public let severity: RiskLevel
        public let lines: [Int]
    }

    public struct EvidenceFinding: Codable, Sendable {
        public let location: String
        public let kind: String
        public let loopholeID: String
        public let loopholeTitle: String
        public let risk: RiskLevel
        public let trigger: String
        public let summary: String
        public let sha256: String
        public let byteSize: Int
        public let isExecutable: Bool
        public let symlinkTarget: String?
        public let indicators: [EvidenceIndicator]
        /// The contents as display text (hidden characters made visible). Stored as a JSON string only.
        public let content: String
        public let contentTruncated: Bool
    }

    public struct Indicators: Codable, Sendable {
        public var urls: [String] = []
        public var domains: [String] = []
        public var ipAddresses: [String] = []
        public var emailAddresses: [String] = []
        public var browserExtensionIDs: [String] = []
        public var isEmpty: Bool { urls.isEmpty && domains.isEmpty && ipAddresses.isEmpty && emailAddresses.isEmpty && browserExtensionIDs.isEmpty }
    }

    public struct Outcome: Codable, Sendable {
        public let cleanedCopy: String
        public let removed: [String]
        public let kept: [String]
        public let verifiedClean: Bool
        public let completedAt: Date

        public init(cleanedCopy: String, removed: [String], kept: [String], verifiedClean: Bool, completedAt: Date) {
            self.cleanedCopy = cleanedCopy
            self.removed = removed
            self.kept = kept
            self.verifiedClean = verifiedClean
            self.completedAt = completedAt
        }
    }

    public let id: String
    public let createdAt: Date
    /// Kept until the person deletes it, whatever the retention setting.
    public var pinned: Bool = false
    /// Whether the "about to be deleted" notification has gone out.
    public var expiryWarned: Bool = false
    /// When GitStrip will delete this record (and its held original): nil when pinned.
    /// Worked out from the current retention setting, so changing the setting applies to existing records.
    public var expiresAt: Date? { pinned ? nil : createdAt.addingTimeInterval(Retention.interval) }
    public let toolVersion: String
    public let source: Source
    public let nestedArchives: [NestedArchive]
    /// Entry names of the top-level archive, as listed by the archive (capped).
    public let archiveEntries: [String]
    public let archiveEntriesTruncated: Bool
    public let scannedFileCount: Int
    public let repositories: [String]
    public let findings: [EvidenceFinding]
    public let indicators: Indicators
    public var outcome: Outcome?
    /// What the person reporting tells GitStrip about the contact. Filled in after a detection.
    public var incident: IncidentDetails = IncidentDetails()
    /// Where the original archive went, if GitStrip moved it to the holding area.
    public var quarantine: QuarantineInfo?
    /// The link GitStrip downloaded the archive from, when the person gave it a link (repository or direct).
    public var fetchedFrom: String?
    /// The branch, tag or commit of a repository link (nil: the default branch).
    public var fetchedRef: String?
    /// A check of the reporter's Mac for traces of this malware, if they ran one and added it.
    public var macCheck: MacCheck.Result?
    /// Whether this archive met the threshold for being treated as malicious.
    public var flaggedMalicious: Bool = false
    /// The user's own notes: who sent it, where, when.
    public var notes: String

    public var overallRisk: RiskLevel? { findings.map(\.risk).max() }

    static let maxContentPerFinding = 512 * 1024
    static let maxEntries = 20_000

    enum CodingKeys: String, CodingKey {
        case id, createdAt, pinned, expiryWarned, toolVersion, source, nestedArchives, archiveEntries, archiveEntriesTruncated,
             scannedFileCount, repositories, findings, indicators, outcome, incident, quarantine, flaggedMalicious, notes, fetchedFrom, fetchedRef, macCheck
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        expiryWarned = try c.decodeIfPresent(Bool.self, forKey: .expiryWarned) ?? false
        toolVersion = try c.decode(String.self, forKey: .toolVersion)
        source = try c.decode(Source.self, forKey: .source)
        nestedArchives = try c.decode([NestedArchive].self, forKey: .nestedArchives)
        archiveEntries = try c.decode([String].self, forKey: .archiveEntries)
        archiveEntriesTruncated = try c.decode(Bool.self, forKey: .archiveEntriesTruncated)
        scannedFileCount = try c.decode(Int.self, forKey: .scannedFileCount)
        repositories = try c.decode([String].self, forKey: .repositories)
        findings = try c.decode([EvidenceFinding].self, forKey: .findings)
        indicators = try c.decode(Indicators.self, forKey: .indicators)
        outcome = try c.decodeIfPresent(Outcome.self, forKey: .outcome)
        incident = try c.decodeIfPresent(IncidentDetails.self, forKey: .incident) ?? IncidentDetails()
        quarantine = try c.decodeIfPresent(QuarantineInfo.self, forKey: .quarantine)
        flaggedMalicious = try c.decodeIfPresent(Bool.self, forKey: .flaggedMalicious) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        fetchedFrom = try c.decodeIfPresent(String.self, forKey: .fetchedFrom)
        fetchedRef = try c.decodeIfPresent(String.self, forKey: .fetchedRef)
        macCheck = try c.decodeIfPresent(MacCheck.Result.self, forKey: .macCheck)
    }

    public init(workspace: Workspace, report: ScanReport, now: Date = Date()) {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: workspace.source.path)
        id = UUID().uuidString
        createdAt = now
        toolVersion = GitStripInfo.version
        source = Source(name: workspace.source.lastPathComponent, path: workspace.source.path, isArchive: workspace.isArchive,
                        byteSize: (attrs?[.size] as? NSNumber)?.int64Value ?? 0, modified: attrs?[.modificationDate] as? Date,
                        digests: workspace.layers.first?.digests)
        nestedArchives = workspace.layers.dropFirst().map {
            NestedArchive(chain: $0.chain, digests: $0.digests, entryCount: $0.entries.count)
        }
        let entries = workspace.layers.first?.entries ?? []
        archiveEntries = Array(entries.prefix(EvidenceRecord.maxEntries))
        archiveEntriesTruncated = entries.count > EvidenceRecord.maxEntries
        scannedFileCount = report.scannedFileCount
        repositories = report.repositories
        findings = report.findings.map { f in
            EvidenceFinding(
                location: f.location, kind: f.kind.label, loopholeID: f.loopholeID, loopholeTitle: f.loophole.title,
                risk: f.risk, trigger: f.trigger, summary: f.summary, sha256: f.sha256, byteSize: f.byteSize,
                isExecutable: f.isExecutable, symlinkTarget: f.symlinkTarget,
                indicators: f.indicators.map { EvidenceIndicator(title: $0.title, severity: $0.severity, lines: $0.lines) },
                content: String(f.content.prefix(EvidenceRecord.maxContentPerFinding)),
                contentTruncated: f.isTruncated || f.content.count > EvidenceRecord.maxContentPerFinding)
        }
        indicators = IndicatorExtractor.extract(from: report.findings.map(\.content))
        outcome = nil
        notes = ""
        flaggedMalicious = Quarantine.isMalicious(report)
    }
}

/// What the person who received the archive knows about who sent it. Every field is optional:
/// whatever is filled in goes into the PDF report.
public struct IncidentDetails: Codable, Sendable, Equatable {
    public struct Screenshot: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        /// File name inside the record's attachments folder (always a PNG GitStrip re-encoded).
        public var file: String
        public var caption: String
        public var addedAt: Date
        public var sha256: String
        public var pixelWidth: Int
        public var pixelHeight: Int
    }

    // Who
    public var contactName = ""
    public var claimedRole = ""
    public var claimedCompany = ""
    public var companyWebsite = ""
    public var emailAddresses = ""
    public var phoneNumbers = ""
    public var profileLinks = ""
    public var selfDescription = ""
    // How
    public var platform = ""
    public var jobTitle = ""
    public var deliveryMethod = ""
    public var downloadURL = ""
    public var firstContact: Date?
    public var fileReceived: Date?
    // Calls
    public var hadVideoCall = false
    public var callPlatform = ""
    public var callParticipants = ""
    // Impact
    public var ranAnything = false
    public var whatRan = ""
    public var losses = ""
    // Anything else
    public var otherNotes = ""
    /// ReportingRegion id: where the person lives, so the report names the right services. Nil means not chosen.
    public var country: String?
    public var screenshots: [Screenshot] = []

    public init() {}

    /// True when no question has been answered (the chosen country alone does not count).
    public var isEmpty: Bool { var c = self; c.country = nil; return c == IncidentDetails() }

    public static let platforms = ["LinkedIn", "Email", "Telegram", "WhatsApp", "Discord", "Slack", "Signal", "X / Twitter",
                                   "Upwork", "Fiverr", "Indeed", "Wellfound / AngelList", "Freelancer", "GitHub", "Other"]
    public static let deliveryMethods = ["File sent directly in a chat", "Email attachment", "Download link (URL)",
                                         "Git repository link (GitHub, GitLab, Bitbucket…)", "Cloud drive link (Google Drive, Dropbox, OneDrive…)",
                                         "Asked to download during a video call", "Other"]

    /// The words to show for a stored platform or delivery method. Records keep the English value
    /// (it is the picker's tag), so changing the app's language never orphans an answer.
    public static func displayName(_ value: String) -> String {
        switch value {
        case "Email": return loc("Email")
        case "Other": return loc("Other")
        case "File sent directly in a chat": return loc("File sent directly in a chat")
        case "Email attachment": return loc("Email attachment")
        case "Download link (URL)": return loc("Download link (URL)")
        case "Git repository link (GitHub, GitLab, Bitbucket…)": return loc("Git repository link (GitHub, GitLab, Bitbucket…)")
        case "Cloud drive link (Google Drive, Dropbox, OneDrive…)": return loc("Cloud drive link (Google Drive, Dropbox, OneDrive…)")
        case "Asked to download during a video call": return loc("Asked to download during a video call")
        default: return value
        }
    }
}

public struct QuarantineInfo: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case held, restored, deleted }
    public var status: Status
    public var originalPath: String
    public var heldPath: String
    public var movedAt: Date
    public var changedAt: Date?

    public init(status: Status, originalPath: String, heldPath: String, movedAt: Date, changedAt: Date? = nil) {
        self.status = status
        self.originalPath = originalPath
        self.heldPath = heldPath
        self.movedAt = movedAt
        self.changedAt = changedAt
    }
}

/// Pulls network indicators out of finding contents for reports.
public enum IndicatorExtractor {
    private static let url = try! NSRegularExpression(pattern: #"\b(?:https?|ftp|wss?|tcp)://[^\s"'<>`)\]\\]+"#, options: [.caseInsensitive])
    private static let ip = try! NSRegularExpression(pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b(?::\d{2,5})?"#)
    private static let email = try! NSRegularExpression(pattern: #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#)
    private static let extensionID = try! NSRegularExpression(pattern: #"\b[a-p]{32}\b"#)

    public static func extract(from texts: [String]) -> EvidenceRecord.Indicators {
        struct Found { var urls = Set<String>(), domains = Set<String>(), ips = Set<String>(), emails = Set<String>(), ids = Set<String>() }
        // Each text on its own core (a scan can have tens of thousands), then merged; sets and the
        // sorting below make the result the same whatever order they finish in.
        let parts = Scanner.parallelMap(texts.count) { i -> Found in
            let text = texts[i]
            var f = Found()
            let range = NSRange(text.startIndex..., in: text)
            for m in url.matches(in: text, range: range) {
                guard let r = Range(m.range, in: text) else { continue }
                let value = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
                f.urls.insert(value)
                if let host = URL(string: value)?.host, host.rangeOfCharacter(from: .letters) != nil { f.domains.insert(host.lowercased()) }
            }
            for m in ip.matches(in: text, range: range) {
                if let r = Range(m.range, in: text) {
                    let value = String(text[r])
                    // Skip version-number lookalikes such as 0.0.0.0 and 1.2.3.4 in package versions.
                    if !value.hasPrefix("0.") { f.ips.insert(value) }
                }
            }
            for m in email.matches(in: text, range: range) {
                if let r = Range(m.range, in: text) { f.emails.insert(String(text[r])) }
            }
            for m in extensionID.matches(in: text, range: range) {
                if let r = Range(m.range, in: text) { f.ids.insert(String(text[r])) }
            }
            return f
        }
        var urls = Set<String>(), domains = Set<String>(), ips = Set<String>(), emails = Set<String>(), ids = Set<String>()
        for f in parts {
            urls.formUnion(f.urls); domains.formUnion(f.domains); ips.formUnion(f.ips)
            emails.formUnion(f.emails); ids.formUnion(f.ids)
        }
        var result = EvidenceRecord.Indicators()
        result.urls = urls.sorted()
        result.domains = domains.sorted()
        result.ipAddresses = ips.sorted()
        result.emailAddresses = emails.sorted()
        result.browserExtensionIDs = ids.sorted()
        return result
    }

    /// "hxxps://evil[.]com" — the standard way to write indicators so they cannot be clicked.
    public static func defang(_ s: String) -> String {
        s.replacingOccurrences(of: "http", with: "hxxp", options: [.caseInsensitive, .anchored])
            .replacingOccurrences(of: "ftp://", with: "fxp://")
            .replacingOccurrences(of: ".", with: "[.]")
            .replacingOccurrences(of: "@", with: "[@]")
    }
}

/// Keeps evidence records in ~/Library/Application Support/GitStrip/Evidence/<id>/: record.json plus
/// an attachments folder of screenshots, both encrypted with EvidenceCrypto. Folders are 0700 and
/// files 0600, and nothing in them is ever executable — suspicious code is only ever text inside
/// the record. Records are deleted when Retention says so, unless pinned.
public final class EvidenceStore: @unchecked Sendable {
    public let directory: URL
    private let fm = FileManager.default

    public static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_EVIDENCE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GitStrip/Evidence", isDirectory: true)
    }

    public init(directory: URL = EvidenceStore.defaultDirectory) {
        self.directory = directory
    }

    private func makePrivateFolder(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    public func folder(for id: String) -> URL { directory.appendingPathComponent(id, isDirectory: true) }
    public func attachmentsFolder(for id: String) -> URL { folder(for: id).appendingPathComponent("attachments", isDirectory: true) }
    private func recordURL(for id: String) -> URL { folder(for: id).appendingPathComponent("record.json") }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func save(_ record: EvidenceRecord) throws {
        try makePrivateFolder(directory)
        try makePrivateFolder(folder(for: record.id))
        let file = recordURL(for: record.id)
        try writePrivate(EvidenceCrypto.seal(EvidenceStore.encoder.encode(record)), to: file)
    }

    /// Writes a 0600 file without a moment where it is readable by others.
    private func writePrivate(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) } else { try fm.moveItem(at: temp, to: url) }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func load(_ id: String) -> EvidenceRecord? {
        guard let data = try? Data(contentsOf: recordURL(for: id)), let plain = try? EvidenceCrypto.open(data),
              let record = try? EvidenceStore.decoder.decode(EvidenceRecord.self, from: plain) else { return nil }
        // Records from before encryption are encrypted as soon as they are read.
        if !EvidenceCrypto.isSealed(data) { try? save(record) }
        return record
    }

    /// Ids of records the person chose to keep, so their held originals are kept too.
    public func pinnedIDs() -> Set<String> {
        guard let ids = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        return Set(ids.compactMap(load).filter(\.pinned).map(\.id))
    }

    /// All unexpired records, newest first.
    public func all(now: Date = Date()) -> [EvidenceRecord] {
        purgeExpired(now: now)
        guard let ids = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        return ids.compactMap(load).sorted { $0.createdAt > $1.createdAt }
    }

    public func delete(_ id: String) {
        try? fm.removeItem(at: folder(for: id))
    }

    /// Re-encodes an image as a PNG (which drops anything hidden in the original file and its
    /// metadata) and stores it with the record. Returns the screenshot entry to add to the incident.
    public func addScreenshot(_ imageData: Data, caption: String, to recordID: String) throws -> IncidentDetails.Screenshot {
        #if canImport(AppKit)
        guard let rep = NSBitmapImageRep(data: imageData) ?? NSImage(data: imageData).flatMap({ $0.tiffRepresentation }).flatMap(NSBitmapImageRep.init(data:)),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw GitStripError.archiveTool(loc("That file is not an image GitStrip can read."))
        }
        let (pixelWidth, pixelHeight) = (rep.pixelsWide, rep.pixelsHigh)
        let folder = attachmentsFolder(for: recordID)
        try makePrivateFolder(self.folder(for: recordID))
        try makePrivateFolder(folder)
        let id = UUID().uuidString
        let file = "\(id).png"
        let url = folder.appendingPathComponent(file)
        try writePrivate(EvidenceCrypto.seal(png), to: url)
        return .init(id: id, file: file, caption: caption, addedAt: Date(), sha256: Hashing.sha256(png),
                     pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        #else
        throw GitStripError.archiveTool(loc("Screenshots can only be added in the Mac app."))
        #endif
    }

    public func removeScreenshot(_ shot: IncidentDetails.Screenshot, from recordID: String) {
        try? fm.removeItem(at: attachmentsFolder(for: recordID).appendingPathComponent(shot.file))
    }

    public func screenshotURL(_ shot: IncidentDetails.Screenshot, recordID: String) -> URL {
        attachmentsFolder(for: recordID).appendingPathComponent(shot.file)
    }

    /// The screenshot's PNG bytes, decrypted.
    public func screenshotData(_ shot: IncidentDetails.Screenshot, recordID: String) -> Data? {
        guard let data = try? Data(contentsOf: screenshotURL(shot, recordID: recordID)) else { return nil }
        return try? EvidenceCrypto.open(data)
    }

    /// For PDFReport.render: loads a record's screenshots.
    public func screenshotLoader(for recordID: String) -> (IncidentDetails.Screenshot) -> Data? {
        { [self] shot in screenshotData(shot, recordID: recordID) }
    }

    /// Deletes records past their retention date (pinned ones are kept), and anything in the folder that
    /// is not a readable record and is older than the retention period.
    @discardableResult
    public func purgeExpired(now: Date = Date()) -> Int {
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for name in names {
            let url = directory.appendingPathComponent(name)
            var expired: Bool
            if let record = load(name) {
                expired = record.expiresAt.map { $0 <= now } ?? false
            } else {
                let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
                expired = now.timeIntervalSince(modified) > Retention.interval || !isDirectory(url)
            }
            if expired, (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    private func isDirectory(_ url: URL) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
    }
}
