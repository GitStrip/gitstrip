import Foundation

/// An opened archive or folder, with every archive nested inside it opened too.
///
/// Each archive is checked before extraction (declared size, entry count, name collisions, and for
/// zips whether its two file lists agree), then extracted into its own temporary folder (a "layer").
/// Stripping edits those folders, rebuilds every git config from the safe list, clears executable bits,
/// then repacks changed nested archives from the inside out. The original archive is never modified.
public final class Workspace: @unchecked Sendable {
    public struct Layer: Sendable {
        public let index: Int
        /// The chain of archives leading here, e.g. "vendor/lib.zip ▸ inner.tgz". Empty for the top level.
        public let chain: String
        /// The folder holding this layer's files.
        public let root: URL
        /// For a nested layer: the archive file inside its parent layer. For the top layer of an archive: the source.
        public let archiveFile: URL?
        public let parent: Int?
        public let depth: Int
        /// Hashes of the archive file as found.
        public let digests: FileDigests?
        /// Entry names as listed by the archive.
        public let entries: [String]
        /// For a single compressed file (`notes.md.gz`): its format. The layer then holds one file.
        var compression: SingleStream.Format? = nil
    }

    public struct StripResult: Sendable {
        public let removed: [String]
        public let notes: [String]
    }

    public static let maxDepth = 6
    public static let maxNestedArchives = 500
    public static let maxDeclaredBytes: Int64 = 8 * 1024 * 1024 * 1024
    public static let maxEntries = 250_000

    public let source: URL
    public let isArchive: Bool
    /// The declared-size limit for this workspace (lower for automatic background checks).
    public let byteLimit: Int64
    public private(set) var layers: [Layer] = []
    /// Findings made while opening archives (unreadable nested archives, archive warnings).
    private var openingFindings: [Finding] = []
    private var totalDeclaredBytes: Int64 = 0
    private let tempDir: URL
    private let fm = FileManager.default

    /// Whether each repository's other branches, tags, stashes and staging area are checked too.
    /// Off only for archives found inside git history, which are checked without going deeper.
    public let scanHistory: Bool
    /// Whether a cleaned copy will be made from this scan. Only then can git "bring back" a stripped
    /// file; a scan that only reports (CI, `gitstrip-scan` without --strip-to) already lists it on disk.
    public var makesCleanCopy = true

    public init(source: URL, byteLimit: Int64 = Workspace.maxDeclaredBytes, scanHistory: Bool = true) throws {
        self.source = source.standardizedFileURL
        self.byteLimit = byteLimit
        self.scanHistory = scanHistory
        self.tempDir = try Housekeeping.makeFolder(prefix: "GitStrip")

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: self.source.path, isDirectory: &isDir) else {
            Housekeeping.removeFolder(tempDir)
            throw GitStripError.archiveTool(loc("\(source.lastPathComponent) could not be found."))
        }
        if isDir.boolValue {
            isArchive = false
            layers.append(Layer(index: 0, chain: "", root: canonicalURL(self.source), archiveFile: nil, parent: nil,
                                depth: 0, digests: nil, entries: []))
        } else {
            guard ArchiveTool.looksLikeArchive(self.source) else {
                Housekeeping.removeFolder(tempDir)
                throw GitStripError.unsupported(source.lastPathComponent)
            }
            isArchive = true
            let root = tempDir.appendingPathComponent("0", isDirectory: true)
            do {
                let listing = try preflight(self.source, displayName: self.source.lastPathComponent, container: "")
                try ArchiveTool.extract(self.source, to: root)
                layers.append(Layer(index: 0, chain: "", root: root, archiveFile: self.source, parent: nil, depth: 0,
                                    digests: Hashing.digests(of: self.source), entries: listing.names))
            } catch {
                Housekeeping.removeFolder(tempDir)
                throw error
            }
        }
        ScanActivity.during("looking for archives inside \(self.source.lastPathComponent)") { expandNested(from: 0) }
    }

    deinit { cleanUp() }

    /// The single folder that holds everything at the top of the scan, as most archives (and a
    /// downloaded repository) have, ignoring `__MACOSX` and `.DS_Store`; nil when there is none, as in
    /// a repository checkout, or when it is hidden. Allow entries and skipped paths may leave out this
    /// folder, and only it.
    public var topFolder: String? {
        guard let root = layers.first?.root,
              let names = try? fm.contentsOfDirectory(atPath: root.path) else { return nil }
        let kept = names.filter { $0 != "__MACOSX" && $0 != ".DS_Store" }
        // A hidden folder (.git, .vscode) is never a wrapper: "hooks/pre-commit" must not mean ".git/hooks/pre-commit".
        guard kept.count == 1, let only = kept.first, !only.hasPrefix("."),
              let values = try? root.appendingPathComponent(only).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else { return nil }
        return only
    }

    /// Whether an archive refused for its size looks made to be refused, so that the person opens it
    /// another way: over the limits that apply even to files opened by hand, or expanding more than
    /// 100 times its size, which filler (zeros, repeated text) does and real projects do not.
    public static func isOutsizedOnPurpose(_ url: URL) -> Bool {
        guard let listing = try? ArchiveTool.list(url) else { return true }
        if listing.names.count > maxEntries || listing.declaredBytes > maxDeclaredBytes { return true }
        let onDisk = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return listing.declaredBytes > 100 * max(onDisk, 1)
    }

    public func cleanUp() {
        Housekeeping.removeFolder(tempDir)
    }

    // MARK: - Pre-flight checks

    /// Lists an archive without extracting it. Throws if it is too big; records warnings for
    /// name collisions and zips whose two file lists disagree.
    @discardableResult
    private func preflight(_ file: URL, displayName: String, container: String) throws -> ArchiveTool.Listing {
        let listing = try ArchiveTool.list(file)
        totalDeclaredBytes += listing.declaredBytes
        if listing.names.count > Workspace.maxEntries || listing.declaredBytes > byteLimit || totalDeclaredBytes > byteLimit {
            throw GitStripError.overLimits(loc("\(displayName) declares \(listing.names.count) entries and \(ByteCountFormatter.string(fromByteCount: listing.declaredBytes, countStyle: .file)) — over GitStrip's limits (\(Workspace.maxEntries) entries, \(ByteCountFormatter.string(fromByteCount: byteLimit, countStyle: .file)) in total). It may be an archive bomb; it was not extracted."))
        }

        // Duplicate names, and names that collide on a Mac (case and Unicode normalisation are ignored there).
        var groups: [String: [String]] = [:]
        for name in listing.names {
            let key = name.decomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            groups[key, default: []].append(name)
        }
        let collisions = groups.values.filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
        if !collisions.isEmpty {
            let text = loc("Entries that overwrite each other when extracted on a Mac:") + "\n\n"
                + collisions.prefix(500).map { $0.map { "  " + TextSanitiser.decode(Data($0.utf8)).text }.joined(separator: "\n") }.joined(separator: "\n\n")
            let touchesGit = collisions.joined().contains { $0.lowercased().contains(".git/") }
            addArchiveWarning(file, displayName: displayName, container: container, loophole: "archive-name-collision",
                              title: loc("\(collisions.count) set(s) of colliding names"),
                              summary: loc("This archive has entries whose names are the same, or differ only in upper/lower case or Unicode form. On a Mac they overwrite each other, and which one survives depends on the tool. The cleaned copy only contains what GitStrip extracted and checked — never extract the original with another tool."),
                              content: text, risk: touchesGit ? .critical : .high)
        }

        // Zips: compare the central directory with the local headers, two ways — our own structural
        // reader, and libarchive's seekable listing against its streaming listing.
        if ArchiveTool.isZip(file) {
            var text = ""
            let structure = ZipStructure.inspect(file)
            for m in structure.mismatches.prefix(500) {
                text += "  " + loc("central directory: \(m.central)") + "\n  " + loc("local header:      \(m.local ?? loc("(missing or unreadable)"))") + "\n\n"
            }
            if !structure.unreferencedLocal.isEmpty {
                text += loc("Local headers no central entry points at (seen only by streaming tools):") + "\n"
                text += structure.unreferencedLocal.prefix(500).map { "  " + $0 }.joined(separator: "\n") + "\n\n"
            }
            if let streamed = try? ArchiveTool.list(file, streaming: true) {
                let a = Set(listing.names), b = Set(streamed.names)
                if a != b || listing.names.count != streamed.names.count {
                    text += loc("libarchive lists different entries when reading the file from the end and from the start.") + "\n"
                    let onlyA = a.subtracting(b).sorted(), onlyB = b.subtracting(a).sorted()
                    if !onlyA.isEmpty { text += loc("Only when read from the end:") + "\n" + onlyA.prefix(500).map { "  " + $0 }.joined(separator: "\n") + "\n" }
                    if !onlyB.isEmpty { text += loc("Only when read from the start:") + "\n" + onlyB.prefix(500).map { "  " + $0 }.joined(separator: "\n") + "\n" }
                    text += loc("Entry counts: \(listing.names.count) and \(streamed.names.count).") + "\n"
                }
            }
            if !text.isEmpty {
                text = loc("This zip names different files depending on which part of it a tool reads.") + "\n\n" + text
                    + "\n" + loc("GitStrip extracted and checked: the local-header names (what was actually written to disk).") + "\n"
                let decoded = TextSanitiser.decode(Data(text.utf8))
                var indicators: [Indicator] = []
                let gitLines = decoded.text.components(separatedBy: "\n").enumerated()
                    .filter { $0.element.lowercased().contains(".git/") || $0.element.lowercased().contains(".git\\") }.map { $0.offset + 1 }
                if !gitLines.isEmpty {
                    indicators.append(Indicator(ruleID: "archive-differential", title: loc("Hidden entries involve git files"),
                                                detail: loc("Hooks or git config that only some tools would extract."), severity: .critical, lines: gitLines))
                }
                indicators.append(Indicator(ruleID: "archive-differential", title: loc("Zip lists disagree"),
                                            detail: loc("This never happens by accident."), severity: .critical, lines: []))
                addArchiveWarning(file, displayName: displayName, container: container, loophole: "archive-differential",
                                  title: loc("Zip contents differ between tools"),
                                  summary: loc("A crafted zip can show one set of files to some tools and a different set to others. This is never accidental. The cleaned copy is built only from what GitStrip extracted and checked, so it is safe; the ORIGINAL is not — do not extract it with any other tool, and treat the sender as malicious."),
                                  content: decoded.text, risk: .critical, indicators: indicators)
            }
        }
        return listing
    }

    private func addArchiveWarning(_ file: URL, displayName: String, container: String, loophole: String, title: String,
                                   summary: String, content: String, risk: RiskLevel, indicators: [Indicator] = []) {
        var finding = Finding(
            kind: .archiveWarning, loophole: loophole, action: .none,
            relativePath: displayName, absolutePath: file, name: title,
            trigger: loc("extracting the original archive with another tool"), summary: summary, content: content,
            indicators: indicators.isEmpty ? [Indicator(ruleID: loophole, title: title, detail: summary, severity: risk, lines: [])] : indicators,
            risk: risk, sha256: Hashing.sha256(of: file))
        finding.container = container
        openingFindings.append(finding)
    }

    // MARK: - Nested archives

    private func expandNested(from index: Int) {
        let layer = layers[index]
        for file in archives(in: layer.root) {
            let name = relative(file, to: layer.root)
            let chain = layer.chain.isEmpty ? name : layer.chain + " ▸ " + name

            if layer.depth + 1 > Workspace.maxDepth {
                addUnreadable(file, layer: layer, severity: .high,
                              reason: loc("It is nested more than \(Workspace.maxDepth) archives deep, which GitStrip does not open. Deep nesting is a common way to hide things from scanners."))
                continue
            }
            if layers.count >= Workspace.maxNestedArchives {
                addUnreadable(file, layer: layer, severity: .high,
                              reason: loc("The archive holds more than \(Workspace.maxNestedArchives) archives, so GitStrip stopped opening them."))
                continue
            }

            let dest = tempDir.appendingPathComponent("\(layers.count)", isDirectory: true)
            do {
                let listing = try preflight(file, displayName: name, container: layer.chain)
                try ArchiveTool.extract(file, to: dest)
                let child = Layer(index: layers.count, chain: chain, root: dest, archiveFile: file, parent: index,
                                  depth: layer.depth + 1, digests: Hashing.digests(of: file), entries: listing.names)
                layers.append(child)
                expandNested(from: child.index)
            } catch {
                try? fm.removeItem(at: dest)
                let failure = ArchiveTool.failure(of: error)
                // Not an archive of files but one compressed file: decompress it and check what is inside.
                if failure == nil, let format = SingleStream.format(of: file) {
                    let innerName = SingleStream.innerName(of: file)
                    do {
                        try fm.createDirectory(at: dest, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        let inner = dest.appendingPathComponent(innerName)
                        try SingleStream.decompress(file, format: format, to: inner,
                                                    limit: max(0, byteLimit - totalDeclaredBytes))
                        totalDeclaredBytes += ((try? fm.attributesOfItem(atPath: inner.path))?[.size] as? NSNumber)?.int64Value ?? 0
                        let child = Layer(index: layers.count, chain: chain, root: dest, archiveFile: file, parent: index,
                                          depth: layer.depth + 1, digests: Hashing.digests(of: file), entries: [innerName],
                                          compression: format)
                        layers.append(child)
                        expandNested(from: child.index)
                        continue
                    } catch {
                        try? fm.removeItem(at: dest)
                        let hostile = ArchiveTool.failure(of: error) == .hostile
                        addUnreadable(file, layer: layer, severity: hostile ? .high : .caution,
                                      reason: hostile ? error.localizedDescription
                                          : loc("It is a single compressed file that could not be decompressed (\(error.localizedDescription)). It may be damaged, or have data hidden after the compressed part."))
                        continue
                    }
                }
                let message = error.localizedDescription
                let locked = failure == .locked
                let hostile = failure == .hostile
                addUnreadable(file, layer: layer, severity: locked || hostile ? .high : .caution,
                              reason: locked
                                ? loc("It is password-protected, so its contents cannot be checked. Anything could be inside, including git hooks.")
                                : hostile ? message
                                : loc("It could not be opened (\(message)). It may be damaged, a format GitStrip cannot read, or a single compressed file rather than an archive."))
            }
        }
    }

    private func archives(in root: URL) -> [URL] {
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                         options: [], errorHandler: { _, _ in true }) else { return [] }
        var result: [URL] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
            if ArchiveTool.looksLikeArchive(url) { result.append(url) }
        }
        return result.sorted { $0.path < $1.path }
    }

    private func addUnreadable(_ file: URL, layer: Layer, severity: RiskLevel, reason: String) {
        let size = ((try? fm.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? 0
        var finding = Finding(
            kind: .unreadableArchive, loophole: "nested-archive-unreadable", action: .delete,
            relativePath: relative(file, to: layer.root), absolutePath: file, name: file.lastPathComponent,
            trigger: loc("nothing runs until it is extracted — then anything inside would be live"),
            summary: loc("An archive inside the archive that GitStrip could not check. \(reason) Stripping deletes this archive from the cleaned copy."),
            content: loc("[\(file.lastPathComponent) — \(size) bytes — not opened]") + "\n\n\(reason)",
            byteSize: size,
            indicators: [Indicator(ruleID: "unreadable-archive", title: loc("Nested archive could not be checked"),
                                   detail: reason, severity: severity, lines: [])],
            risk: severity, sha256: Hashing.sha256(of: file))
        finding.container = layer.chain
        openingFindings.append(finding)
    }

    // MARK: - Scanning

    /// Scans every layer and merges the results.
    public func scanAll() throws -> ScanReport {
        var findings = openingFindings
        var repositories: [String] = []
        var gitDirs: [URL] = []
        var samples: [URL] = []
        var files = 0
        for layer in layers {
            let place = layer.chain.isEmpty ? source.lastPathComponent : layer.chain
            let report = try ScanActivity.during("checking the files in \(place)") {
                try Scanner.scan(root: layer.root, container: layer.chain)
            }
            // Inside node_modules or build output, which are reported (and stripped) as one item each,
            // archives are still opened and anything high or critical in them is listed; lower-risk items
            // are covered by that folder's own item instead of being listed one by one.
            findings += Workspace.insideBundledFolder(layer.chain) ? report.findings.filter { $0.risk >= .high } : report.findings
            if scanHistory {
                // What git could put back on disk later: other branches, tags, stashes, the staging area.
                let removed = makesCleanCopy ? report.findings.filter(\.strippable).map(\.relativePath) : []
                // Repositories are independent, and each mostly waits on git, so they are read side by
                // side; their findings are added in the same order as before.
                let dirs = report.gitDirectories
                let histories = Scanner.parallelMap(dirs.count) { i in
                    ScanActivity.during("reading the git history in \(Workspace.shownPath(dirs[i], under: layer.root, in: place))") {
                        HistoryScanner.scan(gitDir: dirs[i], layerRoot: layer.root, container: layer.chain, removed: removed)
                    }
                }
                for found in histories {
                    findings += found
                }
            }
            repositories += report.repositories.map { layer.chain.isEmpty ? $0 : layer.chain + " ▸ " + $0 }
            gitDirs += report.gitDirectories
            samples += report.inertSamplePaths
            files += report.scannedFileCount
        }
        findings.sort(by: Scanner.order)
        return ScanReport(root: layers[0].root, findings: findings, repositories: repositories, gitDirectories: gitDirs,
                          inertSamplePaths: samples, nestedArchives: layers.dropFirst().map(\.chain),
                          scannedFileCount: files)
    }

    /// Where a repository sits, for progress messages: its path within the layer, after the layer's name.
    static func shownPath(_ gitDir: URL, under root: URL, in name: String) -> String {
        let path = comparablePath(canonicalURL(gitDir)), base = comparablePath(canonicalURL(root))
        guard path.hasPrefix(base + "/") else { return name }
        return name + "/" + path.dropFirst(base.count + 1)
    }

    // MARK: - Stripping

    /// Applies the chosen findings, then hardens every layer: all `.sample` hooks removed, every git config
    /// rebuilt from the safe list (unless the user kept it), every hooks folder a real empty folder, and
    /// executable bits cleared from everything but `#!` scripts. Changed nested archives are repacked.
    /// For a folder this edits the folder (and archives inside it) in place.
    /// - Parameter clearExecutableBits: false only when re-cleaning the sandbox's working copy after a
    ///   run, where the project's own tools (node_modules/.bin) must stay runnable inside the sandbox.
    public func strip(_ chosen: [Finding], report: ScanReport, clearExecutableBits: Bool = true) throws -> StripResult {
        var removed: [String] = []
        var notes: [String] = []
        var touched: [URL] = []
        let chosenIDs = Set(chosen.map(\.id))
        let kept = report.strippable.filter { !chosenIDs.contains($0.id) }
        let keptConfigPaths = Set(kept.filter { $0.action == .rebuildConfig }.map { comparablePath($0.absolutePath) })
        let keptPaths = Set(kept.map { comparablePath($0.absolutePath) })

        func exists(_ url: URL) -> Bool { (try? fm.attributesOfItem(atPath: url.path)) != nil }

        // Remember where linked HEADs pointed, so they can be re-created as ordinary files.
        var headTargets: [String: String] = [:]
        for gitDir in report.gitDirectories {
            if let target = try? fm.destinationOfSymbolicLink(atPath: gitDir.appendingPathComponent("HEAD").path) {
                headTargets[comparablePath(gitDir)] = target
            }
        }

        // 1. Deletions and link replacements.
        for finding in chosen {
            switch finding.action {
            case .delete:
                if exists(finding.absolutePath) { try fm.removeItem(at: finding.absolutePath) }
            case .replaceWithEmptyFolder:
                if exists(finding.absolutePath) { try fm.removeItem(at: finding.absolutePath) }
                try fm.createDirectory(at: finding.absolutePath, withIntermediateDirectories: true)
            case .rebuildConfig, .none:
                break
            }
            touched.append(finding.absolutePath)
            removed.append(finding.location)
        }

        // 2. `.sample` files never run, but hooks folders are left completely empty.
        var sampleCount = 0
        for sample in report.inertSamplePaths where exists(sample) {
            try fm.removeItem(at: sample)
            touched.append(sample)
            sampleCount += 1
        }
        if sampleCount > 0 { notes.append(loc("Removed \(sampleCount) inactive .sample hook file(s) so every hooks folder is empty.")) }

        // 3. Every git folder: rebuild config from the safe list and make sure hooks is an empty real folder.
        var rebuilt = 0
        for gitDir in report.gitDirectories where exists(gitDir) {
            let config = gitDir.appendingPathComponent("config")
            let configPath = comparablePath(config)
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: config.path)) != nil
            if !keptConfigPaths.contains(configPath) && !(isLink && keptPaths.contains(configPath)) {
                var old: String?
                if !isLink, let data = try? Data(contentsOf: config) { old = String(decoding: data, as: UTF8.self) }
                let isBare = gitDir.lastPathComponent.lowercased() != ".git" && !comparablePath(gitDir).contains("/.git/modules/")
                let context = owningLayer(of: gitDir).map { GitConfig.Context(gitDir: gitDir, root: $0.root) }
                let new = GitConfig.rebuild(from: old.map(GitConfig.parse), isBare: isBare, context: context)
                if new != old {
                    if isLink { try fm.removeItem(at: config) }
                    try Data(new.utf8).write(to: config, options: .atomic)
                    touched.append(config)
                    rebuilt += 1
                }
            }
            // A deleted HEAD or objects link is re-created in git's ordinary form, so the folder is
            // still a repository (and still treated as one when the copy is checked again).
            let head = gitDir.appendingPathComponent("HEAD")
            if !exists(head) {
                let target = headTargets[comparablePath(gitDir)] ?? ""
                let ref = target.hasPrefix("refs/") && !target.contains("..") ? target : "refs/heads/main"
                try Data("ref: \(ref)\n".utf8).write(to: head)
                touched.append(head)
            }
            let objects = gitDir.appendingPathComponent("objects")
            if !exists(objects) {
                try fm.createDirectory(at: objects, withIntermediateDirectories: true)
                touched.append(objects)
            }
            let hooks = gitDir.appendingPathComponent("hooks")
            if !exists(hooks) {
                try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
                touched.append(hooks)
            }
        }
        if rebuilt > 0 { notes.append(loc("Rebuilt \(rebuilt) git config file(s) from the safe list.")) }

        // 4. Permissions and special files. Every executable bit is removed — #! scripts included — so
        // nothing in the cleaned copy runs with a double-click or ./name. (An extensionless #! script
        // opens in Terminal and runs when double-clicked, and the cleaned copy carries no download
        // flag from the original files.) Run `chmod +x` yourself on anything you have read and trust.
        // FIFOs, sockets and device files are never needed in source code and are deleted.
        var cleared = 0, special = 0
        for layer in layers {
            for item in allItems(in: layer.root) where !keptPaths.contains(comparablePath(item)) {
                guard let attrs = try? fm.attributesOfItem(atPath: item.path), let type = attrs[.type] as? FileAttributeType else { continue }
                switch type {
                case .typeRegular:
                    guard clearExecutableBits, let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue, perms & 0o7111 != 0 else { continue }
                    try fm.setAttributes([.posixPermissions: perms & 0o0666], ofItemAtPath: item.path)
                    touched.append(item)
                    cleared += 1
                case .typeDirectory:
                    // Folders need their x bit; only setuid/setgid/sticky are dropped.
                    if let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue, perms & 0o7000 != 0 {
                        try fm.setAttributes([.posixPermissions: perms & 0o0777], ofItemAtPath: item.path)
                        touched.append(item)
                    }
                case .typeSymbolicLink:
                    continue
                default:
                    try fm.removeItem(at: item)
                    touched.append(item)
                    special += 1
                }
            }
        }
        if cleared > 0 { notes.append(loc("Removed executable permission from \(cleared) file(s). Nothing in the cleaned copy can be run with a double-click; use chmod +x on scripts you have read and trust.")) }
        if special > 0 { notes.append(loc("Deleted \(special) special file(s) (pipes, sockets or devices).")) }

        // 5. Repack changed nested archives from the deepest up.
        var dirty = Set<Int>()
        for path in touched {
            if let layer = owningLayer(of: path) { dirty.insert(layer.index) }
        }
        for layer in layers.sorted(by: { $0.depth > $1.depth }) where dirty.contains(layer.index) {
            guard let parent = layer.parent, let file = layer.archiveFile else { continue }
            guard exists(file) else { dirty.insert(parent); continue }   // deleted by a finding (e.g. a disguised file)
            if let format = layer.compression {
                // One compressed file: if what was inside was stripped, the compressed file goes too;
                // otherwise it is compressed again in its own format.
                let inner = layer.root.appendingPathComponent(layer.entries.first ?? "")
                if layer.entries.isEmpty || !exists(inner) {
                    try fm.removeItem(at: file)
                    notes.append(loc("Deleted \(layer.chain): the file compressed inside it was stripped."))
                } else {
                    let temp = tempDir.appendingPathComponent("repack-\(layer.index)\(format.suffix)")
                    try? fm.removeItem(at: temp)
                    try SingleStream.compress(inner, format: format, to: temp)
                    try fm.removeItem(at: file)
                    try fm.moveItem(at: temp, to: file)
                    notes.append(loc("Compressed \(layer.chain) again after cleaning what was inside it."))
                }
                dirty.insert(parent)
                continue
            }
            let disguised = ArchiveTool.suffix(of: file) == nil
            let suffix = disguised ? ".zip" : ArchiveTool.outputSuffix(for: file)
            let sameFormat = disguised || ArchiveTool.splitName(file).suffix.lowercased() == suffix.lowercased()
            let target = sameFormat ? file
                : file.deletingLastPathComponent().appendingPathComponent(ArchiveTool.splitName(file).base + suffix)
            let temp = tempDir.appendingPathComponent("repack-\(layer.index)\(suffix)")
            try? fm.removeItem(at: temp)
            try ArchiveTool.create(from: layer.root, to: temp, formatSuffix: suffix)
            try fm.removeItem(at: file)
            if exists(target) { try fm.removeItem(at: target) }
            try fm.moveItem(at: temp, to: target)
            dirty.insert(parent)
            if disguised {
                notes.append(loc("\(layer.chain) is an archive disguised with another file extension. It was cleaned and kept under the same name (written as zip)."))
            } else if !sameFormat {
                notes.append(loc("\(layer.chain) could not be written back in its own format, so it was repacked as \(target.lastPathComponent)."))
            } else {
                notes.append(loc("Repacked nested archive \(layer.chain)."))
            }
        }

        return StripResult(removed: removed, notes: notes)
    }

    /// Packs the (stripped) top level into a new archive. The format follows the output's suffix.
    public func writeCleanedArchive(to output: URL) throws {
        guard isArchive else { return }
        var output = output
        if ArchiveTool.suffix(of: output) == nil { output.appendPathExtension("zip") }
        let temp = tempDir.appendingPathComponent("output-\(UUID().uuidString)" + (ArchiveTool.suffix(of: output) ?? ".zip"))
        try ArchiveTool.create(from: layers[0].root, to: temp)
        if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
        try fm.moveItem(at: temp, to: output)
        Workspace.markQuarantined(output, from: source)
    }

    /// Gives the cleaned copy the same "downloaded from the internet" flag as the original (or a new
    /// one), so macOS keeps asking before anything extracted from it is opened for the first time.
    public static func markQuarantined(_ url: URL, from original: URL?) {
        #if os(macOS)
        let name = "com.apple.quarantine"
        var value: [UInt8] = []
        if let original {
            let size = getxattr(original.path, name, nil, 0, 0, 0)
            if size > 0 {
                value = [UInt8](repeating: 0, count: size)
                if getxattr(original.path, name, &value, size, 0, 0) != size { value = [] }
            }
        }
        if value.isEmpty {
            value = Array(String(format: "0081;%08x;GitStrip;", Int(Date().timeIntervalSince1970)).utf8)
        }
        _ = setxattr(url.path, name, value, value.count, 0, 0)
        #endif
    }

    public static func defaultOutputName(for source: URL) -> String {
        ArchiveTool.splitName(source).base + "-hooks-stripped" + ArchiveTool.outputSuffix(for: source)
    }

    // MARK: - Helpers

    /// Whether an archive chain starts inside node_modules or a build output folder.
    static func insideBundledFolder(_ chain: String) -> Bool {
        guard let first = chain.components(separatedBy: " ▸ ").first, !first.isEmpty else { return false }
        return first.split(separator: "/").dropLast().contains {
            $0 == "node_modules" || ToolRule.buildOutputFolders.contains($0.lowercased())
        }
    }

    private func allItems(in root: URL) -> [URL] {
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in true }) else { return [] }
        return walker.compactMap { $0 as? URL }
    }

    private func owningLayer(of url: URL) -> Layer? {
        let path = comparablePath(url)
        return layers
            .filter { path.hasPrefix(comparablePath($0.root) + "/") }
            .max { $0.root.path.count < $1.root.path.count }
    }

    private func relative(_ url: URL, to root: URL) -> String {
        let path = comparablePath(url)
        let base = comparablePath(root)
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
    }
}
