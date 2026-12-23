import Foundation

/// The holding area. When GitStrip decides an archive is malicious it moves the original out of
/// the way — out of Downloads, out of reach of a double-click or an auto-extracting browser — into
/// ~/Library/Application Support/GitStrip/Quarantine/<record id>/. It stays there, under a name
/// Finder will not open, until the person deletes it, restores it, or the retention period passes
/// (90 days by default; never, if its evidence record is pinned).
public final class Quarantine: @unchecked Sendable {
    public struct Item: Codable, Sendable, Identifiable {
        public let id: String
        public let originalPath: String
        public let originalName: String
        public let isFolder: Bool
        public let movedAt: Date
        public let sha256: String
        public let byteSize: Int64
        /// The rating that caused the move, for display.
        public let reason: String

        /// When it will be deleted under the current retention setting (unless its record is pinned).
        public var expiresAt: Date { movedAt.addingTimeInterval(Retention.interval) }
    }
    public let directory: URL
    private let fm = FileManager.default

    public static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_QUARANTINE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GitStrip/Quarantine", isDirectory: true)
    }

    public init(directory: URL = Quarantine.defaultDirectory) {
        self.directory = directory
    }

    /// The rule for moving a file to the holding area:
    /// - anything rated high or critical that GitStrip would strip;
    /// - a warning that the archive itself was crafted (zip lists that disagree, colliding names);
    /// - **any live hook** in a git folder, or in a folder core.hooksPath points at, whatever its rating.
    ///   Git never copies hooks when cloning, so a live hook inside a download was put there on purpose,
    ///   and a harmless-looking hook can start code kept elsewhere.
    /// Editor settings or a .husky folder on their own do not count: ordinary projects have them.
    public static func isMalicious(_ report: ScanReport) -> Bool {
        !serious(report).isEmpty
    }

    static func serious(_ report: ScanReport) -> [Finding] {
        report.findings.filter {
            ($0.risk >= .high && ($0.strippable || $0.kind == .archiveWarning))
                || ($0.kind == .gitHistory && $0.loopholeID == "git-history" && $0.risk == .critical)
                || ($0.strippable && ($0.kind == .gitHook || $0.kind == .customHooksPathHook))
        }
    }

    public static func reason(_ report: ScanReport) -> String {
        let serious = serious(report)
        let high = serious.filter { $0.risk >= .high }.count
        let critical = serious.filter { $0.risk == .critical }.count
        let hooks = serious.filter { $0.kind == .gitHook || $0.kind == .customHooksPathHook }.count
        var parts: [String] = []
        if high > 0 { parts.append(critical > 0 ? loc("\(high) high-risk finding(s), \(critical) critical") : loc("\(high) high-risk finding(s)")) }
        if hooks > 0 { parts.append(loc("\(hooks) live git hook(s)")) }
        return parts.joined(separator: "; ")
    }

    /// "is malicious" when something is rated high or critical, otherwise a plainer description.
    public static func headline(_ report: ScanReport) -> String {
        serious(report).contains { $0.risk >= .high } ? loc("is malicious") : loc("contains live git hooks")
    }

    private func folder(_ id: String) -> URL { directory.appendingPathComponent(id, isDirectory: true) }
    private func metaURL(_ id: String) -> URL { folder(id).appendingPathComponent("item.json") }
    /// The held file. The ".held" name means Finder and Archive Utility will not open it on a double-click.
    public func heldURL(_ item: Item) -> URL { folder(item.id).appendingPathComponent("original.held") }

    /// Moves `url` into the holding area under `id` (use the evidence record's id).
    public func hold(_ url: URL, id: String, reason: String, now: Date = Date()) throws -> Item {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw GitStripError.archiveTool(loc("\(url.lastPathComponent) is no longer where it was."))
        }
        for dir in [directory, folder(id)] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        let size = isDir.boolValue ? 0 : ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let item = Item(id: id, originalPath: url.path, originalName: url.lastPathComponent, isFolder: isDir.boolValue,
                        movedAt: now,
                        sha256: isDir.boolValue ? "" : Hashing.sha256(of: url), byteSize: size, reason: reason)
        // Metadata first: a held file is never left without a record of where it came from.
        let data = try EvidenceStore.encoder.encode(item)
        try data.write(to: metaURL(id), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metaURL(id).path)
        let target = heldURL(item)
        do {
            try fm.moveItem(at: url, to: target)   // a rename on the same volume, copy-then-delete across volumes
        } catch {
            try? fm.removeItem(at: folder(id))
            throw error
        }
        if !item.isFolder {
            try? fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: target.path)
        }
        return item
    }

    public func load(_ id: String) -> Item? {
        guard let data = try? Data(contentsOf: metaURL(id)) else { return nil }
        return try? EvidenceStore.decoder.decode(Item.self, from: data)
    }

    public func all(now: Date = Date(), pinned: Set<String> = []) -> [Item] {
        purgeExpired(now: now, pinned: pinned)
        guard let ids = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        return ids.compactMap(load).sorted { $0.movedAt > $1.movedAt }
    }

    /// Moves the original back. If something now has its name, " (restored)" is added.
    /// Returns where it went.
    @discardableResult
    public func restore(_ item: Item, to destination: URL? = nil) throws -> URL {
        let original = destination ?? URL(fileURLWithPath: item.originalPath)
        let parent = original.deletingLastPathComponent()
        guard fm.fileExists(atPath: parent.path) else {
            throw GitStripError.archiveTool(loc("The folder it came from (\(parent.path)) no longer exists."))
        }
        var target = original
        if fm.fileExists(atPath: target.path) {
            let split = ArchiveTool.splitName(original)
            target = parent.appendingPathComponent(split.base + " (restored)" + split.suffix)
        }
        let held = heldURL(item)
        if !item.isFolder { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: held.path) }
        try fm.moveItem(at: held, to: target)
        Workspace.markQuarantined(target, from: nil)
        try? fm.removeItem(at: folder(item.id))
        return target
    }

    /// Deletes the held original for good.
    public func delete(_ item: Item) throws {
        let held = heldURL(item)
        if !item.isFolder { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: held.path) }
        try fm.removeItem(at: folder(item.id))
    }

    @discardableResult
    /// `pinned`: record ids the person chose to keep (EvidenceStore.pinnedIDs()).
    public func purgeExpired(now: Date = Date(), pinned: Set<String> = []) -> Int {
        guard let ids = try? fm.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for id in ids where !pinned.contains(id) {
            let expired = load(id).map { $0.expiresAt <= now } ?? true
            if expired {
                let held = folder(id).appendingPathComponent("original.held")
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: held.path)
                if (try? fm.removeItem(at: folder(id))) != nil { removed += 1 }
            }
        }
        return removed
    }
}
