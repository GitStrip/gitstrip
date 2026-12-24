#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// A list of findings a project's maintainers have read and trust, kept in their own repository
/// (the GitHub Action reads `.github/gitstrip-allow`; `gitstrip-scan --allow-file` reads any file).
///
/// Each line names a path and either a fingerprint of its contents or a rule:
///
///     scripts/build.sh      sha256:3f9a…   # our release build
///     .vscode               rule:vscode    # shared editor settings, changed often
///
/// A fingerprint allows only the exact contents that were read: if the file (or, for a folder,
/// anything in it) changes, the finding comes back, marked as changed since it was allowed. A rule
/// allows that kind of finding at that path whatever it contains, which is weaker.
///
/// The scanner never reads an allow list from the folder or archive it is scanning unless told to:
/// a downloaded project could otherwise allow its own hooks.
public struct AllowList: Sendable {
    public struct Entry: Sendable, Equatable {
        public enum Pin: Sendable, Equatable {
            case fingerprint(String)   // "sha256:<hex>", lower case
            case rule(String)
        }
        public let path: String
        public let pin: Pin
        public let line: Int
    }

    public let entries: [Entry]
    /// Lines that could not be read, with their line numbers, in plain words.
    public let problems: [String]

    public static let defaultPath = ".github/gitstrip-allow"

    public init(entries: [Entry], problems: [String] = []) {
        self.entries = entries
        self.problems = problems
    }

    public static func load(_ url: URL) throws -> AllowList {
        parse(try String(contentsOf: url, encoding: .utf8))
    }

    public static func parse(_ text: String) -> AllowList {
        var entries: [Entry] = []
        var problems: [String] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let number = index + 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            // Tokens split on whitespace; the pin is the last token before an optional "# note".
            var tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if let note = tokens.firstIndex(where: { $0.hasPrefix("#") }), note > 1 { tokens.removeSubrange(note...) }
            guard tokens.count >= 2, let pinText = tokens.last else {
                problems.append("line \(number): expected a path followed by sha256:… or rule:…")
                continue
            }
            let path = normalise(tokens.dropLast().joined(separator: " "))
            guard !path.isEmpty else {
                problems.append("line \(number): the path is empty")
                continue
            }
            let lower = pinText.lowercased()
            if lower.hasPrefix("sha256:") {
                let hex = String(lower.dropFirst(7))
                guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else {
                    problems.append("line \(number): a sha256 fingerprint has 64 hexadecimal characters")
                    continue
                }
                entries.append(Entry(path: path, pin: .fingerprint("sha256:" + hex), line: number))
            } else if lower.hasPrefix("rule:") {
                let rule = String(pinText.dropFirst(5))
                guard LoopholeCatalogue.exists(rule) else {
                    problems.append("line \(number): there is no rule called \"\(rule)\" (gitstrip-scan --list-rules lists them)")
                    continue
                }
                entries.append(Entry(path: path, pin: .rule(rule), line: number))
            } else {
                problems.append("line \(number): expected sha256:… or rule:… after the path")
            }
        }
        return AllowList(entries: entries, problems: problems)
    }

    /// Paths are compared as written in the report: relative, with forward slashes, no leading "./".
    static func normalise(_ path: String) -> String {
        var p = path.replacingOccurrences(of: "\\", with: "/")
        while p.hasPrefix("./") { p.removeFirst(2) }
        return p.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // MARK: Matching

    public struct Outcome: Sendable {
        public var kept: [Finding] = []
        public var allowed: [Finding] = []
        /// Kept findings at a path that has a fingerprint entry which no longer matches.
        public var changed: Set<UUID> = []
        /// Entries that matched no finding (the file is gone or no longer flagged). An entry whose
        /// fingerprint no longer matches is not unused: its finding is in `changed`.
        public var unused: [Entry] = []
        public var fingerprints: [UUID: String] = [:]
    }

    public func apply(to findings: [Finding]) -> Outcome {
        var outcome = Outcome()
        var used = Set<Int>()
        for finding in findings {
            let print = AllowList.fingerprint(of: finding)
            outcome.fingerprints[finding.id] = print
            let keys = AllowList.keys(for: finding)
            var allowed = false
            var stale = false
            for (index, entry) in entries.enumerated() where keys.contains(entry.path) {
                switch entry.pin {
                case .fingerprint(let pinned):
                    if pinned == print { allowed = true } else { stale = true }
                    used.insert(index)
                case .rule(let rule):
                    if rule == finding.loopholeID { allowed = true; used.insert(index) }
                }
            }
            if allowed {
                outcome.allowed.append(finding)
            } else {
                outcome.kept.append(finding)
                if stale { outcome.changed.insert(finding.id) }
            }
        }
        outcome.unused = entries.enumerated().filter { !used.contains($0.offset) }.map(\.element)
        return outcome
    }

    /// The path an allow entry names for this finding. Inside a nested archive it starts with the
    /// archive chain, as the report shows it ("vendor/lib.zip ▸ hooks/pre-commit").
    public static func path(for finding: Finding) -> String {
        let path = normalise(finding.relativePath)
        return finding.container.isEmpty ? path : "\(finding.container) ▸ \(path)"
    }

    /// The paths an entry may use: as reported, and (at the top level) without the scan's single top
    /// folder, which an archive usually has, so one list works for a checkout and its archive.
    static func keys(for finding: Finding) -> Set<String> {
        let full = path(for: finding)
        guard finding.container.isEmpty else { return [full] }
        let parts = full.split(separator: "/", omittingEmptySubsequences: true)
        var keys: Set<String> = [full]
        if parts.count > 1 { keys.insert(parts.dropFirst().joined(separator: "/")) }
        return keys
    }

    /// The line to add to an allow list to trust this finding as it is now.
    public static func line(for finding: Finding, fingerprint: String) -> String {
        "\(path(for: finding))  \(fingerprint)  # \(finding.loophole.title)"
    }

    // MARK: Fingerprints

    /// A fingerprint of what the finding is about: the file's SHA-256 (the same as `shasum -a 256`),
    /// a link's target, or for a folder every file in it. A finding with nothing on disk (from git
    /// history or another branch) is fingerprinted by its rule, name and contents.
    public static func fingerprint(of finding: Finding) -> String {
        if let target = finding.symlinkTarget { return "sha256:" + Hashing.sha256(Data("link\n\(target)".utf8)) }
        if !finding.sha256.isEmpty { return "sha256:" + finding.sha256 }
        let url = finding.absolutePath
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue, let tree = treeDigest(url) { return "sha256:" + tree }
            if !isDirectory.boolValue { let file = Hashing.sha256(of: url); if !file.isEmpty { return "sha256:" + file } }
        }
        let text = "finding\n\(finding.loopholeID)\n\(finding.name)\n\(finding.content)"
        return "sha256:" + Hashing.sha256(Data(text.utf8))
    }

    /// Every entry in a folder, in order: name, and the file's hash or the link's target. Past the
    /// limits, files are listed by name and size only, so a huge folder stays quick to fingerprint.
    static func treeDigest(_ root: URL, maxEntries: Int = 20_000, maxBytes: Int = 256 << 20) -> String? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: []) else { return nil }
        let rootPath = root.standardizedFileURL.path
        var items: [(String, URL, URLResourceValues)] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            var rel = url.standardizedFileURL.path
            if rel.hasPrefix(rootPath) { rel.removeFirst(rootPath.count) }
            items.append((rel, url, values))
            if items.count > maxEntries { break }
        }
        items.sort { $0.0 < $1.0 }
        let full = items.count <= maxEntries && items.reduce(0) { $0 + ($1.2.fileSize ?? 0) } <= maxBytes
        var digest = SHA256()
        digest.update(data: Data((full ? "tree\n" : "listing\n").utf8))
        for (rel, url, values) in items {
            var line = rel
            if values.isSymbolicLink == true {
                line += " -> " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "")
            } else if values.isDirectory == true {
                line += "/"
            } else if full {
                line += " " + Hashing.sha256(of: url)
            } else {
                line += " \(values.fileSize ?? 0)"
            }
            digest.update(data: Data((line + "\n").utf8))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
