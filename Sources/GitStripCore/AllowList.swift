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
        // Lines end at a line feed only, as git and code review show them: a lone carriage return or a
        // Unicode line separator does not start a new entry (a reviewer would see one line, a comment).
        var body = text
        if body.unicodeScalars.first == "\u{FEFF}" { body.unicodeScalars.removeFirst() }
        // (Split on the scalar: as a Swift Character, "\r\n" is not "\n".)
        for (index, rawLine) in body.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let number = index + 1
            var raw = String(String.UnicodeScalarView(rawLine))
            if raw.hasSuffix("\r") { raw.removeLast() }
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.unicodeScalars.contains(where: { $0 != "\t" && AllowList.isHidden($0) }) {
                problems.append("line \(number): has control or invisible characters (line breaks, direction marks), which are not allowed")
                continue
            }
            // Tokens split on spaces and tabs. The pin is the first sha256:… or rule:… token after the
            // path; anything after it must be a "# note". A path is never written with a token that
            // starts with "#", "sha256:" or "rule:" (see `unwritableReason`), so the split is unambiguous.
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let pinIndex = tokens.indices.dropFirst().first(where: { AllowList.isPinToken(tokens[$0]) }) else {
                problems.append("line \(number): expected a path followed by sha256:… or rule:…")
                continue
            }
            if pinIndex + 1 < tokens.count, !tokens[pinIndex + 1].hasPrefix("#") {
                problems.append("line \(number): only a \"# note\" may follow sha256:… or rule:…")
                continue
            }
            let pathTokens = tokens[..<pinIndex]
            if pathTokens.contains(where: { $0.hasPrefix("#") }) {
                problems.append("line \(number): a path cannot have a part starting with #")
                continue
            }
            let path = normalise(pathTokens.joined(separator: " "))
            guard !path.isEmpty else {
                problems.append("line \(number): the path is empty")
                continue
            }
            let pinText = tokens[pinIndex]
            let lower = pinText.lowercased()
            if lower.hasPrefix("sha256:") {
                let hex = String(lower.dropFirst(7))
                guard hex.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
                    problems.append("line \(number): a sha256 fingerprint has 64 hexadecimal characters")
                    continue
                }
                entries.append(Entry(path: path, pin: .fingerprint("sha256:" + hex), line: number))
            } else {
                let rule = String(pinText.dropFirst(5))
                guard LoopholeCatalogue.exists(rule) else {
                    problems.append("line \(number): there is no rule called \"\(rule)\" (gitstrip-scan --list-rules lists them)")
                    continue
                }
                entries.append(Entry(path: path, pin: .rule(rule), line: number))
            }
        }
        return AllowList(entries: entries, problems: problems)
    }

    static func isPinToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        return lower.hasPrefix("sha256:") || lower.hasPrefix("rule:")
    }

    /// Control characters, invisible formatting (direction overrides, zero-width marks) and line or
    /// paragraph separators: characters that make a line read differently from what it holds.
    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: return true
        default: return false
        }
    }

    /// Paths in an allow list (as written by people): relative, forward slashes, no leading "./".
    static func normalise(_ path: String) -> String {
        var p = path.replacingOccurrences(of: "\\", with: "/")
        while p.hasPrefix("./") { p.removeFirst(2) }
        return p.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Why a path cannot be written in an allow list so that it reads back as the same path, or nil
    /// when it can. A finding at such a path is never allowed and gets no line to paste: a crafted
    /// file name could otherwise turn the suggested line into a different entry (a second line, a
    /// rule instead of a fingerprint, another archive's path).
    public static func unwritableReason(_ path: String) -> String? {
        if path.isEmpty { return "it has no path" }
        if path.unicodeScalars.contains(where: isHidden) { return "its name has control or invisible characters" }
        if path.contains("▸") { return "its name has the ▸ character" }
        if path.contains("\\") || path.contains("\"") { return "its name has a backslash or a double quote" }
        if path.unicodeScalars.contains(where: { $0 != " " && $0.properties.isWhitespace }) { return "its name has tabs or unusual spaces" }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains(where: { $0.isEmpty || $0.hasPrefix(" ") || $0.hasSuffix(" ") || $0 == "." || $0 == ".." }) || path.contains("  ") {
            return "its name has leading, trailing or repeated spaces"
        }
        let tokens = path.split(separator: " ").map(String.init)
        if tokens.contains(where: { $0.hasPrefix("#") || isPinToken($0) }) {
            return "a part of its name starts with #, sha256: or rule:"
        }
        return nil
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
        /// Each finding's fingerprint; missing for a finding that cannot be fingerprinted (see `fingerprint(of:)`).
        public var fingerprints: [UUID: String] = [:]
        /// The scan's single top folder, if it had one (see `keys(for:topFolder:)`).
        public var topFolder: String?
    }

    /// `topFolder` is the single folder that wraps everything in the scan (an archive's top folder),
    /// if there is one: entries may leave it out. Folder scans of a repository have none.
    public func apply(to findings: [Finding], topFolder: String? = nil) -> Outcome {
        var outcome = Outcome()
        outcome.topFolder = topFolder
        var used = Set<Int>()
        // Paths are compared byte for byte: two names that only look alike, or that differ only in
        // Unicode form (distinct files on Linux), are different paths.
        let entryKeys = entries.map { Array($0.path.utf8) }
        for finding in findings {
            let print = AllowList.fingerprint(of: finding)
            if let print { outcome.fingerprints[finding.id] = print }
            let keys = AllowList.keys(for: finding, topFolder: topFolder)
            var allowed = false
            var stale = false
            for (index, entry) in entries.enumerated() where keys.contains(entryKeys[index]) {
                switch entry.pin {
                case .fingerprint(let pinned):
                    if let print, pinned == print { allowed = true } else { stale = true }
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
        finding.container.isEmpty ? finding.relativePath : "\(finding.container) ▸ \(finding.relativePath)"
    }

    /// Why no allow entry can name this finding, or nil when one can.
    public static func unwritableReason(for finding: Finding) -> String? {
        let parts = finding.container.isEmpty ? [] : finding.container.components(separatedBy: " ▸ ")
        for part in parts + [finding.relativePath] {
            if let reason = unwritableReason(part) { return reason }
        }
        return nil
    }

    /// The paths an entry may use, as bytes: as reported, and at the top level without the scan's
    /// single top folder (`topFolder`, from an archive), so one list works for a checkout and its
    /// archive. Only that exact folder is left out: in a folder scan, `.vscode` does not also mean
    /// `packages/app/.vscode`. A finding whose path cannot be written in an allow list has no keys.
    static func keys(for finding: Finding, topFolder: String? = nil) -> Set<[UInt8]> {
        guard unwritableReason(for: finding) == nil else { return [] }
        let full = path(for: finding)
        var keys: Set<[UInt8]> = [Array(full.utf8)]
        if finding.container.isEmpty, let topFolder, !topFolder.isEmpty,
           full.utf8.starts(with: (topFolder + "/").utf8) {
            keys.insert(Array(full.utf8.dropFirst(topFolder.utf8.count + 1)))
        }
        return keys
    }

    /// The line to add to an allow list to trust this finding as it is now, or nil if it cannot be
    /// trusted by fingerprint (`note(for:)` says why).
    public static func line(for finding: Finding, fingerprint: String?) -> String? {
        guard let fingerprint, unwritableReason(for: finding) == nil else { return nil }
        return "\(path(for: finding))  \(fingerprint)  # \(finding.loophole.title)"
    }

    /// Why a finding has no line to paste, in plain words; nil when it has one.
    public static func note(for finding: Finding, fingerprint: String?) -> String? {
        if let reason = unwritableReason(for: finding) {
            return "This cannot be allowed: \(reason). Rename it if you trust it."
        }
        if fingerprint == nil {
            return "This cannot be allowed by fingerprint (too large, unreadable, a link to a folder or outside the project, or nothing on disk). A rule:\(finding.loopholeID) entry allows it whatever it contains."
        }
        return nil
    }

    // MARK: Fingerprints

    public static let maxTreeEntries = 20_000
    public static let maxTreeBytes = 256 << 20

    /// A fingerprint of what the finding is about: the file's SHA-256 (the same as `shasum -a 256`),
    /// a link's target and what it points to, or for a folder every file in it.
    ///
    /// Nil when the contents cannot all be read, and so cannot be pinned: git history and other branches
    /// (the report only names what is there, and depends on the files on disk too), an unreadable file, a folder over 20,000
    /// entries or 256 MB, a link to a folder or to somewhere outside the scanned project. Such a
    /// finding can only be allowed with a rule entry; a fingerprint entry for it always comes back.
    public static func fingerprint(of finding: Finding) -> String? {
        // What git could put on disk depends on the files on disk as well as the git folder (and, for a
        // linked worktree, on another git folder), so no fingerprint of the folder covers it.
        if finding.kind == .gitHistory { return nil }
        let url = finding.absolutePath
        let root = scanRoot(of: finding)
        if let target = finding.symlinkTarget {
            var budget = maxTreeBytes
            guard let pointee = linkedContents(link: url, target: target, root: root, budget: &budget) else { return nil }
            return "sha256:" + Hashing.sha256(Data("link\n\(target)\n\(pointee)".utf8))
        }
        if !finding.relatedFiles.isEmpty { return relatedDigest(finding, root: root).map { "sha256:" + $0 } }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else { return nil }
        if values.isDirectory == true {
            return treeDigest(url, root: root).map { "sha256:" + $0 }
        }
        if !finding.sha256.isEmpty { return "sha256:" + finding.sha256 }
        guard values.isRegularFile == true else { return nil }
        let file = Hashing.sha256(of: url)
        return file.isEmpty ? nil : "sha256:" + file
    }

    /// A finding made from several files (a Cargo.toml and its build script, a package.json and the
    /// script its postinstall runs): each file's path and contents, so changing any of them brings the
    /// finding back. Nil if any of them is not a readable regular file inside the project.
    static func relatedDigest(_ finding: Finding, root: URL?) -> String? {
        guard let root else { return nil }
        let fm = FileManager.default
        var digest = SHA256()
        digest.update(data: Data("files1\n".utf8))
        var budget = maxTreeBytes
        for file in [finding.absolutePath] + finding.relatedFiles {
            let resolved = canonicalURL(file)
            guard inside(resolved, root: root),
                  let attributes = try? fm.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.intValue else { return nil }
            budget -= size
            let hash = Hashing.sha256(of: file)
            guard budget >= 0, !hash.isEmpty else { return nil }
            let path = comparablePath(resolved), base = comparablePath(root)
            let rel = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
            digest.update(data: Data("\(rel.utf8.count):\(rel) \(hash)\n".utf8))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The folder the finding's path is relative to (found by taking its path off its location).
    static func scanRoot(of finding: Finding) -> URL? {
        let parts = finding.relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, finding.absolutePath.isFileURL else { return nil }
        var root = finding.absolutePath.standardizedFileURL
        for part in parts.reversed() {
            guard root.lastPathComponent == part else { return nil }
            root.deleteLastPathComponent()
        }
        return canonicalURL(root)
    }

    /// What a link points to, for its fingerprint: "file <sha256>" or "missing". Nil when it points to
    /// a folder, something that is not a file, or outside the scanned project (its contents could
    /// change without the project changing, and GitStrip does not hash files outside the project).
    static func linkedContents(link: URL, target: String, root: URL?, budget: inout Int) -> String? {
        let base = link.deletingLastPathComponent()
        let joined = target.hasPrefix("/") ? URL(fileURLWithPath: target) : base.appendingPathComponent(target)
        let fm = FileManager.default
        guard fm.fileExists(atPath: joined.path) else {
            // A broken link: its target text is pinned, if that would land inside the project.
            let lexical = (target.hasPrefix("/") ? joined : canonicalURL(base).appendingPathComponent(target)).standardizedFileURL
            guard let root, inside(lexical, root: root) else { return nil }
            return "missing"
        }
        let resolved = canonicalURL(joined)
        guard let root, inside(resolved, root: root),
              let attributes = try? fm.attributesOfItem(atPath: resolved.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= maxTreeBytes else { return nil }
        budget -= size
        guard budget >= 0 else { return nil }
        let hash = Hashing.sha256(of: resolved)
        return hash.isEmpty ? nil : "file \(hash)"
    }

    static func inside(_ url: URL, root: URL) -> Bool {
        let path = comparablePath(url), base = comparablePath(root)
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Every entry in a folder, in order, each with its kind, its name, and the file's hash and
    /// executable bit or the link's target and what it points to. Names are written with their length
    /// so that no name can pass for another entry. Nil past 20,000 entries or 256 MB, or when anything
    /// in it cannot be read: the folder then cannot be pinned (a listing of names and sizes would let
    /// a file change with its size kept).
    static func treeDigest(_ root: URL, root scanRoot: URL? = nil, maxEntries: Int = AllowList.maxTreeEntries,
                           maxBytes: Int = AllowList.maxTreeBytes) -> String? {
        final class Failure: @unchecked Sendable { var failed = false }
        let failure = Failure()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                                          errorHandler: { _, _ in failure.failed = true; return false }) else { return nil }
        let rootPath = root.standardizedFileURL.path
        var items: [(String, URL, URLResourceValues)] = []
        var bytes = 0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            var rel = url.standardizedFileURL.path
            guard rel.hasPrefix(rootPath + "/") else { return nil }
            rel.removeFirst(rootPath.count + 1)
            items.append((rel, url, values))
            bytes += values.isRegularFile == true ? (values.fileSize ?? 0) : 0
            if items.count > maxEntries || bytes > maxBytes { return nil }
        }
        if failure.failed { return nil }
        items.sort { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
        let fm = FileManager.default
        var budget = maxBytes - bytes   // files reached through links count too
        var digest = SHA256()
        digest.update(data: Data("tree2\n".utf8))
        func field(_ text: String) -> String { "\(text.utf8.count):\(text)" }
        for (rel, url, values) in items {
            var line: String
            if values.isSymbolicLink == true {
                guard let target = try? fm.destinationOfSymbolicLink(atPath: url.path),
                      let pointee = linkedContents(link: url, target: target, root: scanRoot ?? canonicalURL(root), budget: &budget) else { return nil }
                line = "l \(field(rel)) \(field(target)) \(pointee)"
            } else if values.isDirectory == true {
                line = "d \(field(rel))"
            } else if values.isRegularFile == true {
                let hash = Hashing.sha256(of: url)
                guard !hash.isEmpty else { return nil }
                let executable = fm.isExecutableFile(atPath: url.path) ? "x" : "-"
                line = "f \(field(rel)) \(hash) \(executable)"
            } else {
                line = "o \(field(rel))"   // a pipe, socket or device: never read
            }
            digest.update(data: Data((line + "\n").utf8))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
