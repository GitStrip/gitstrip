#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Checks what git could put on disk *later*: every branch, tag and stash, and the staging area.
///
/// The scam this answers: the branch you are shown is clean, and you are then asked to
/// `git checkout docs`, which brings an editor task, a hidden repository or an archive onto disk.
/// The working-tree scan cannot see any of that, because it lives in git's object store. And files
/// GitStrip removed but git still tracks come straight back with `git checkout -- .`.
///
/// How it stays safe: git is run against a private *shadow* git folder holding only a copy of the
/// refs, a minimal config written by GitStrip and links to the object folders — never the
/// repository's own config, hooks, alternates or info files. Git only reads objects (for-each-ref,
/// cat-file, ls-files); nothing is checked out and nothing in the repository is changed.
public enum HistoryScanner {
    public struct Limits: Sendable {
        public var maxRefs = 200
        /// Blob bytes read to look for archives and link targets, across the whole repository.
        public var maxBlobBytes = 256 * 1024 * 1024
        public var maxBlobSize = 64 * 1024 * 1024
        public var maxArchives = 40
        public var maxItems = 400
        public init() {}
    }

    /// Something risky that git would put on disk.
    struct Item: Hashable {
        let path: String
        let reason: String
        let severity: RiskLevel
    }

    /// The git found on this Mac (or Linux machine), or nil. On a Mac, /usr/bin/git is only a stub
    /// until the developer tools are installed, and calling it would pop up an installer.
    public static func gitExecutable() -> URL? {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_GIT"], fm.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        #if os(macOS)
        let developerGits = ["/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        return developerGits.first(where: { fm.isExecutableFile(atPath: $0) }).map { URL(fileURLWithPath: $0) }
        #else
        return fm.isExecutableFile(atPath: "/usr/bin/git") ? URL(fileURLWithPath: "/usr/bin/git") : nil
        #endif
    }

    /// Findings for one git folder: risky content on branches, tags, stashes and in the staging area,
    /// and removed files that git still tracks. `removed` holds the working-tree paths (relative to
    /// the layer root) that GitStrip's scan will strip.
    public static func scan(gitDir: URL, layerRoot: URL, container: String, removed: [String],
                            scanArchives: Bool = true, limits: Limits = Limits()) -> [Finding] {
        let fm = FileManager.default
        // A linked worktree's folder (it has a commondir) shares the common folder's branches, tags and
        // stashes, which are scanned with that folder. It has its own HEAD and staging area, though:
        // `git checkout -- .` in the worktree restores from them, so they are checked here.
        var commonDir = gitDir
        var worktree: WorktreeLink?
        if fm.fileExists(atPath: gitDir.appendingPathComponent("commondir").path) {
            guard let link = WorktreeLink(gitDir: gitDir, layerRoot: layerRoot) else { return [] }
            commonDir = link.commonDir
            worktree = link
        }
        let objects = commonDir.appendingPathComponent("objects")
        guard (try? fm.destinationOfSymbolicLink(atPath: objects.path)) == nil,
              isDirectory(objects) else { return [] }
        let repoLabel = relative(gitDir, to: layerRoot)
        guard let git = gitExecutable() else {
            return [unchecked(gitDir: gitDir, layerRoot: layerRoot, container: container,
                              reason: loc("Git is not installed on this Mac, so GitStrip could not read this repository's other branches, tags and stashes."))]
        }
        do {
            // One pool per repository, so what one leaves behind is freed before the next is read.
            return try Scanner.drainingTemporaries {
                let session = try Session(git: git, gitDir: commonDir, ownDir: worktree?.gitDir, limits: limits, scanArchives: scanArchives)
                defer { session.close() }
                return try session.run(repoLabel: repoLabel, layerRoot: layerRoot, container: container, removed: removed,
                                       worktree: worktree)
            }
        } catch {
            return [unchecked(gitDir: gitDir, layerRoot: layerRoot, container: container,
                              reason: loc("GitStrip could not read this repository's history (\(error.localizedDescription))."))]
        }
    }

    /// A linked worktree's git folder: the common folder it shares history with, and the work tree it
    /// belongs to, if that is in the project and its `.git` file really points back here. When the work
    /// tree is not known, nothing in the worktree's HEAD or staging area counts as already on disk.
    struct WorktreeLink {
        let gitDir: URL
        let commonDir: URL
        /// The work tree, relative to the layer root ("" for the top), or nil if it is not known.
        let root: String?

        init?(gitDir: URL, layerRoot: URL) {
            func firstLine(_ url: URL) -> String? {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                return line.isEmpty ? nil : line
            }
            func resolve(_ path: String, from base: URL) -> URL {
                canonicalURL(URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL)
            }
            guard let common = firstLine(gitDir.appendingPathComponent("commondir")) else { return nil }
            let commonDir = resolve(common, from: gitDir)
            guard HistoryScanner.inside(commonDir, layerRoot), !FileManager.default.fileExists(atPath: commonDir.appendingPathComponent("commondir").path) else { return nil }
            self.gitDir = gitDir
            self.commonDir = commonDir
            var root: String?
            if let back = firstLine(gitDir.appendingPathComponent("gitdir")) {
                let dotGit = resolve(back, from: gitDir)
                if dotGit.lastPathComponent == ".git", HistoryScanner.inside(dotGit, layerRoot),
                   let pointer = firstLine(dotGit), pointer.lowercased().hasPrefix("gitdir:"),
                   comparablePath(resolve(String(pointer.dropFirst("gitdir:".count)).trimmingCharacters(in: .whitespaces),
                                          from: dotGit.deletingLastPathComponent())) == comparablePath(canonicalURL(gitDir)) {
                    let rootURL = dotGit.deletingLastPathComponent()
                    root = comparablePath(rootURL) == comparablePath(canonicalURL(layerRoot)) ? "" : HistoryScanner.relative(rootURL, to: canonicalURL(layerRoot))
                }
            }
            self.root = root
        }
    }

    static func inside(_ url: URL, _ root: URL) -> Bool {
        let path = comparablePath(url), base = comparablePath(canonicalURL(root))
        return path == base || path.hasPrefix(base + "/")
    }

    static func unchecked(gitDir: URL, layerRoot: URL, container: String, reason: String) -> Finding {
        var finding = Finding(
            kind: .gitHistory, loophole: "git-history-unchecked", action: .none,
            relativePath: relative(gitDir, to: layerRoot), absolutePath: gitDir, name: loc("Other branches not checked"),
            trigger: loc("git checkout <branch>, git switch, git stash pop"),
            summary: loc("\(reason) Scammers often show you a clean branch and then ask you to switch to another one. Do not switch branches, pop stashes or restore files in this repository."),
            content: reason, indicators: [], risk: .caution)
        finding.container = container
        return finding
    }

    // MARK: - Session

    struct GitError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    final class Session {
        let git: URL
        let shadow: URL
        let home: URL
        let emptyTree: URL
        let limits: Limits
        let scanArchives: Bool
        let hashLength: Int
        var blobBudget: Int
        var archivesOpened = 0
        var catFile: CatFile?
        /// Risky items inside a tree, keyed by tree id and depth below the work tree.
        var treeCache: [String: [Item]] = [:]
        var blobVerdicts: [String: (String, RiskLevel)?] = [:]

        /// Set for a linked worktree: its own git folder, holding its HEAD, staging area and own refs.
        let ownDir: URL?
        /// The git folder this session reads for (the worktree's own folder, for a linked worktree).
        let shadowSource: URL

        init(git: URL, gitDir: URL, ownDir: URL? = nil, limits: Limits, scanArchives: Bool) throws {
            self.ownDir = ownDir
            self.shadowSource = ownDir ?? gitDir
            self.git = git
            self.limits = limits
            self.scanArchives = scanArchives
            self.blobBudget = limits.maxBlobBytes
            let fm = FileManager.default
            let base = try Housekeeping.makeFolder(prefix: "GitStrip-history")
            shadow = base.appendingPathComponent("git", isDirectory: true)
            home = base.appendingPathComponent("home", isDirectory: true)
            emptyTree = base.appendingPathComponent("worktree", isDirectory: true)
            for dir in [shadow, home, emptyTree] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }

            // Only the settings git needs to read objects; nothing from the repository's own config runs.
            let original = (try? String(contentsOf: gitDir.appendingPathComponent("config"), encoding: .utf8)).map(GitConfig.parse)
            let entries = original?.entries ?? []
            func value(_ section: String, _ key: String) -> String? {
                entries.last { $0.section == section && $0.subsection == nil && $0.key == key }?.value
            }
            let version = value("core", "repositoryformatversion").flatMap { Int($0) } ?? 0
            let objectFormat = value("extensions", "objectformat")?.lowercased()
            let refStorage = value("extensions", "refstorage")?.lowercased()
            hashLength = objectFormat == "sha256" ? 64 : 40
            var config = "[core]\n\trepositoryformatversion = \(version >= 1 ? 1 : 0)\n\tbare = true\n"
            if version >= 1 {
                var ext = ""
                if objectFormat == "sha256" { ext += "\tobjectformat = sha256\n" }
                if refStorage == "reftable" { ext += "\trefstorage = reftable\n" }
                if !ext.isEmpty { config += "[extensions]\n" + ext }
            }
            try config.write(to: shadow.appendingPathComponent("config"), atomically: true, encoding: .utf8)

            // Objects: links to each object folder and pack, but never objects/info (alternates).
            let objects = shadow.appendingPathComponent("objects")
            try fm.createDirectory(at: objects, withIntermediateDirectories: true)
            let originalObjects = gitDir.appendingPathComponent("objects")
            for name in (try? fm.contentsOfDirectory(atPath: originalObjects.path)) ?? [] where name != "info" {
                let item = originalObjects.appendingPathComponent(name)
                guard (try? fm.destinationOfSymbolicLink(atPath: item.path)) == nil else { continue }
                try fm.createSymbolicLink(at: objects.appendingPathComponent(name), withDestinationURL: item)
            }

            // Refs, packed refs, reftable, the stash's reflog and the index: copied, links skipped.
            for name in ["refs", "reftable", "packed-refs", "logs/refs/stash"] {
                Session.copyWithoutLinks(gitDir.appendingPathComponent(name), to: shadow.appendingPathComponent(name))
            }
            // A worktree's HEAD, staging area and own refs (refs/bisect, refs/worktree) are in its own folder.
            if let ownDir { Session.copyWithoutLinks(ownDir.appendingPathComponent("refs"), to: shadow.appendingPathComponent("refs")) }
            // A split index (core.splitIndex) keeps most entries in sharedindex.<id> beside it.
            let indexDir = ownDir ?? gitDir
            let shared = ((try? fm.contentsOfDirectory(atPath: indexDir.path)) ?? []).filter { $0.hasPrefix("sharedindex.") }
            for name in ["index", "HEAD"] + Session.pseudoRefs + shared {
                Session.copyWithoutLinks(indexDir.appendingPathComponent(name), to: shadow.appendingPathComponent(name))
            }
            try fm.createDirectory(at: shadow.appendingPathComponent("refs"), withIntermediateDirectories: true)
            let head = shadow.appendingPathComponent("HEAD")
            let headText = (try? String(contentsOf: head, encoding: .utf8)) ?? ""
            if !(headText.hasPrefix("ref: refs/") || headText.prefix(hashLength).allSatisfy(\.isHexDigit) && headText.count >= hashLength) {
                try "ref: refs/heads/main\n".write(to: head, atomically: true, encoding: .utf8)
            }
        }

        func close() {
            catFile?.close()
            Housekeeping.removeFolder(shadow.deletingLastPathComponent())
        }

        static func copyWithoutLinks(_ source: URL, to destination: URL) {
            let fm = FileManager.default
            guard let attrs = try? fm.attributesOfItem(atPath: source.path), let type = attrs[.type] as? FileAttributeType else { return }
            switch type {
            case .typeRegular:
                try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: source, to: destination)
            case .typeDirectory:
                try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
                for name in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] {
                    copyWithoutLinks(source.appendingPathComponent(name), to: destination.appendingPathComponent(name))
                }
            default:
                return
            }
        }

        var environment: [String: String] {
            ["GIT_DIR": shadow.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
             "GIT_ATTR_NOSYSTEM": "1", "HOME": home.path, "XDG_CONFIG_HOME": home.path,
             "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_NO_REPLACE_OBJECTS": "1",
             "GIT_INDEX_FILE": shadow.appendingPathComponent("index").path,
             "PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        }

        /// Settings passed on every call, in case a future git reads something new.
        var safety: [String] {
            ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false",
             "-c", "protocol.allow=never", "-c", "safe.directory=*", "--no-pager"]
        }

        func gitOutput(_ args: [String], allowFailure: Bool = false) throws -> Data {
            let process = Process()
            process.executableURL = git
            process.arguments = safety + args
            process.environment = environment
            process.currentDirectoryURL = home
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            try process.run()
            Housekeeping.track(process)
            defer { Housekeeping.untrack(process) }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            if process.terminationStatus != 0 && !allowFailure {
                throw GitError(message: errText.split(separator: "\n").first.map(String.init) ?? loc("git exited with \(Int(process.terminationStatus))"))
            }
            return data
        }

        // MARK: Scan

        func run(repoLabel: String, layerRoot: URL, container: String, removed: [String], worktree: WorktreeLink? = nil) throws -> [Finding] {
            catFile = try CatFile(git: git, arguments: safety + ["cat-file", "--batch"], environment: environment, directory: home)

            // Every ref: branches, remote-tracking branches, tags, the stash, notes, replacements.
            let refsText = String(decoding: try gitOutput(["for-each-ref", "--format=%(objectname) %(refname)"]), as: UTF8.self)
            let currentBranch = currentRef()
            // The current branch, then branches (what "git checkout docs" uses), stashes, tags and the rest,
            // so that hundreds of tags or filler branches cannot push the one a scam names past the limit.
            func rank(_ ref: String) -> Int {
                if ref == currentBranch { return 0 }
                if ref.hasPrefix("refs/heads/") || ref.hasPrefix("refs/remotes/") { return 1 }
                if ref == "refs/stash" { return 2 }
                return ref.hasPrefix("refs/tags/") ? 3 : 4
            }
            // A linked worktree: the shared branches, tags and stashes are the common folder's to report;
            // here only its own current branch and its own refs.
            let ownRefs = Set(ownDir.map { Session.refNames(under: $0.appendingPathComponent("refs")) } ?? [])
            let refs: [(ref: String, oid: String)] = refsText.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                if ownDir != nil, String(parts[1]) != currentBranch, !ownRefs.contains(String(parts[1])) { return nil }
                return (String(parts[1]), String(parts[0]))
            }
            var sources: [(label: String, oid: String)] = refs.enumerated()
                .sorted { (rank($0.element.ref), $0.offset) < (rank($1.element.ref), $1.offset) }
                .map { (Session.label(for: $0.element.ref), $0.element.oid) }
            if currentBranch == nil, let detached = String(decoding: try gitOutput(["rev-parse", "--verify", "-q", "HEAD"], allowFailure: true), as: UTF8.self)
                .split(separator: "\n").first, !detached.isEmpty {
                sources.append((Session.detachedLabel, String(detached)))
            }
            // Older stashes live only in the stash's reflog.
            let stashes = ownDir != nil ? [] : String(decoding: try gitOutput(["log", "-g", "--format=%H", "refs/stash"], allowFailure: true), as: UTF8.self)
                .split(separator: "\n").dropFirst()
            for (index, oid) in stashes.enumerated() { sources.append(("stash@{\(index + 1)}", String(oid))) }
            // Commits named by ORIG_HEAD, FETCH_HEAD and the like: "git reset --hard ORIG_HEAD" or
            // "git merge FETCH_HEAD" puts them on disk, and they need not be on any branch.
            for name in Session.pseudoRefs {
                let text = (try? String(contentsOf: shadow.appendingPathComponent(name), encoding: .utf8)) ?? ""
                for line in text.split(separator: "\n") {
                    let oid = line.prefix { $0.isHexDigit }
                    if oid.count == hashLength { sources.append((name, String(oid))) }
                }
            }
            var truncatedRefs = false

            var where_: [Item: [String]] = [:]
            var order: [Item] = []
            func note(_ item: Item, _ label: String) {
                if where_[item] == nil { order.append(item) }
                if !(where_[item]?.contains(label) ?? false) { where_[item, default: []].append(label) }
            }
            let currentLabel = currentBranch.map(Session.label(for:))
            var headTree: String?
            // The limit counts distinct snapshots: refs that point at a tree already read cost nothing,
            // so a hundred branches made from the same commit do not use it up.
            var trees = Set<String>()
            // Every snapshot each label stands for: FETCH_HEAD lists several commits under one name.
            var treesOf: [String: Set<String>] = [:]
            for (index, source) in sources.enumerated() {
                if index >= limits.maxRefs * 20 { truncatedRefs = true; break }
                guard let tree = try rootTree(of: source.oid) else { continue }
                if source.label == currentLabel { headTree = tree }
                treesOf[source.label, default: []].insert(tree)
                if !trees.contains(tree) {
                    guard trees.count < limits.maxRefs else { truncatedRefs = true; continue }
                    trees.insert(tree)
                }
                // Reading a tree makes many temporary objects; free them per snapshot, or a few large
                // repositories in one scan hold gigabytes between them.
                let found = try Scanner.drainingTemporaries { try riskyItems(tree: tree, depth: 0) }
                for item in found { note(item, source.label) }
            }
            if currentBranch == nil, let detached = sources.first(where: { $0.label == Session.detachedLabel }) { headTree = try rootTree(of: detached.oid) }

            // The staging area: `git checkout -- .` restores from here.
            let stagedOrNil = try stagedEntries()
            let staged = stagedOrNil ?? []
            let stagingUnread = stagedOrNil == nil
            for item in try riskyItems(paths: staged) { note(item, Session.stagingLabel) }

            // Files GitStrip removes from the working tree that git still has.
            // A linked worktree whose work tree is not known has nothing "on disk" (and nothing it can
            // match with what GitStrip removes).
            let knownRoot = worktree == nil ? gitDirWorktreeRoot(layerRoot: layerRoot, repoLabel: repoLabel) : worktree?.root
            let worktreeRoot = knownRoot ?? "\u{0}"
            var comesBack: [String] = []
            var removedInRepo: Set<String> = []
            // Compared in any letter case: on a Mac, .VSCode on disk is the .vscode git writes back.
            for path in removed {
                guard let inRepo = Session.path(path, under: worktreeRoot) else { continue }
                let lower = inRepo.lowercased()
                removedInRepo.insert(lower)
                let inIndex = staged.contains { $0.path.lowercased() == lower || $0.path.lowercased().hasPrefix(lower + "/") }
                let inHead = try headTree.map { try treeHasPath($0, inRepo) } ?? false
                if inIndex || inHead { comesBack.append(inRepo) }
            }

            // What is on disk already is covered by the working-tree scan (and, if GitStrip removes it,
            // by "comes back"). Report everything else: other branches, tags and stashes, and anything on
            // the current branch or in the staging area that is not on disk — git checkout -- . restores it.
            // A ref holding exactly the checked-out snapshot (origin/main after a clone or a CI checkout)
            // puts nothing new on disk, so it counts as the current branch. A name that stands for several
            // snapshots (FETCH_HEAD) counts only if every one of them is the checked-out snapshot.
            let sameAsHead = headTree.map { head in treesOf.filter { $0.value == [head] }.map(\.key) } ?? []
            let currentSources = Set([currentLabel, Session.detachedLabel, Session.stagingLabel].compactMap { $0 } + sameAsHead)
            let worktreeURL = worktreeRoot.isEmpty ? layerRoot : layerRoot.appendingPathComponent(worktreeRoot)
            let rootKnown = knownRoot != nil
            // "On disk" means git would write nothing new there: every file it holds under that path is
            // already on disk with the same contents and type. A name alone is not enough: the files on
            // disk may differ from HEAD and the staging area (an archive made after editing, a crafted
            // index), and `git reset --hard`, `git stash` or `git checkout -- .` put git's copy back.
            var diskBudget = DiskBudget()
            func onDisk(_ item: Item, labels: Set<String>) throws -> Bool {
                guard rootKnown else { return false }
                let trimmed = item.path.hasSuffix("/") ? String(item.path.dropLast()) : item.path
                for label in labels {
                    if label == Session.stagingLabel {
                        let inside = staged.filter { trimmed.isEmpty || $0.path == trimmed || $0.path.hasPrefix(trimmed + "/") }
                        if inside.isEmpty { return false }
                        for entry in inside where !(try diskHolds(TreeEntry(mode: Session.canonicalMode(entry.mode), name: "", oid: entry.oid),
                                                                  at: entry.path, under: worktreeURL, budget: &diskBudget)) { return false }
                    } else {
                        guard let trees = treesOf[label], !trees.isEmpty else { return false }
                        for tree in trees {
                            guard let entry = try entry(in: tree, at: trimmed),
                                  try diskHolds(entry, at: trimmed, under: worktreeURL, budget: &diskBudget) else { return false }
                        }
                    }
                }
                return true
            }
            // A package.json whose install triggers are the same as the one on disk at that path is
            // already shown by the working-tree scan; only branches that add or change them matter.
            // The description cuts long commands short, so two that differ only after the cut are not
            // the same: those count only if the files are identical (onDisk).
            func sameAsOnDisk(_ item: Item) -> Bool {
                let isComposer = item.path == "composer.json" || item.path.hasSuffix("/composer.json")
                guard rootKnown, item.path == "package.json" || item.path.hasSuffix("/package.json") || isComposer,
                      let data = try? Data(contentsOf: worktreeURL.appendingPathComponent(item.path)) else { return false }
                let triggers = isComposer ? Scanner.composerInstallTriggers(data) : Scanner.packageInstallTriggers(data)
                guard triggers.allSatisfy({ $0.count <= 160 }) else { return false }
                return (isComposer ? Session.composerReason(data) : Session.packageReason(data)) == item.reason
            }
            // Reported unless every branch, tag, stash or index entry holding it has exactly what is on
            // disk at that path, which the working-tree scan already covers: an older commit named by
            // ORIG_HEAD after a pull, or a tag of the same files, puts nothing new on disk. Something
            // GitStrip removes is still reported when another branch or tag holds it, since checking
            // that out brings it back (the current commit and staging area are covered just above).
            func removedHere(_ item: Item) -> Bool {
                let trimmed = (item.path.hasSuffix("/") ? String(item.path.dropLast()) : item.path).lowercased()
                return removedInRepo.contains { $0 == trimmed || $0.hasPrefix(trimmed + "/") || trimmed.hasPrefix($0 + "/") }
            }
            let elsewhere = try order.filter { item in
                let labels = Set(where_[item] ?? [])
                if !labels.isSubset(of: currentSources) && removedHere(item) { return true }
                return try !onDisk(item, labels: labels) && !sameAsOnDisk(item)
            }
            // An index git could not read here (split or damaged) is reported, never taken to be empty.
            let stagingNote = stagingUnread ? [HistoryScanner.unchecked(
                gitDir: shadowSource, layerRoot: layerRoot, container: container,
                reason: loc("GitStrip could not read this repository's staging area, which git checkout -- . restores files from."))] : []
            guard !elsewhere.isEmpty || !comesBack.isEmpty || truncatedRefs || blobBudget <= 0 else { return stagingNote }

            var text = ""
            var indicators: [Indicator] = []
            var line = 1
            func add(_ s: String) { text += s + "\n"; line += 1 }
            if !elsewhere.isEmpty {
                add(loc("Git would put these on disk (shown with the branches, tags or stashes that hold them):"))
                add("")
                for item in elsewhere.prefix(limits.maxItems) {
                    let labels = where_[item] ?? []
                    let firstLabels = labels.prefix(6).joined(separator: ", ")
                    let shownLabels = labels.count > 6 ? loc("\(firstLabels) and \(labels.count - 6) more") : firstLabels
                    indicators.append(Indicator(ruleID: "history-item", title: "\(item.path) — \(item.reason)",
                                                detail: loc("On \(shownLabels)."), severity: item.severity, lines: [line]))
                    add("• \(item.path)\n    \(item.reason)\n    " + loc("on \(shownLabels)"))
                    line += 1
                }
                if elsewhere.count > limits.maxItems { add(loc("…and \(elsewhere.count - limits.maxItems) more.")) }
                add("")
            }
            if !comesBack.isEmpty {
                add(loc("Removed from the cleaned copy, but still tracked by git. `git checkout -- .`, `git stash`, `git reset --hard` or switching branches puts them back:"))
                add("")
                for path in comesBack.prefix(100) { add("• \(path)") }
                indicators.append(Indicator(ruleID: "history-comes-back", title: loc("\(comesBack.count) removed item(s) are still tracked by git"),
                                            detail: loc("Ordinary git commands restore them."), severity: .high, lines: []))
                add("")
            }
            if truncatedRefs { add(loc("Only \(limits.maxRefs) different snapshots among the branches, tags and stashes were checked (the current branch and other branches first); the rest were not.")) }
            if blobBudget <= 0 { add(loc("The repository is large: some files were checked by name only.")) }

            let worst = indicators.map(\.severity).max() ?? .caution
            let branchNames = Set(elsewhere.flatMap { where_[$0] ?? [] }).sorted()
            let summary: String
            if !elsewhere.isEmpty {
                summary = loc("Other branches, tags or stashes in this repository hold things that would run or hide code once git puts them on disk (\(branchNames.prefix(4).joined(separator: ", ") + (branchNames.count > 4 ? "…" : ""))). Scammers often show you a clean branch and then ask you to switch to another one, for example git checkout docs. Do not switch branches, pop stashes or restore files in this repository; GitStrip cannot remove what is stored in git's history.")
            } else if comesBack.isEmpty {
                summary = loc("This repository has more branches, tags or stashes than GitStrip checks, and nothing risky was found in those it checked. Do not switch to a branch or tag you were told to use without checking it first.")
            } else {
                summary = loc("GitStrip removed these from the files on disk, but git still tracks them, so ordinary git commands bring them back. Do not restore files, stash or switch branches in this repository.")
            }
            var finding = Finding(
                kind: .gitHistory, loophole: "git-history", action: .none,
                relativePath: repoLabel, absolutePath: URL(fileURLWithPath: repoLabel, relativeTo: layerRoot),
                name: !elsewhere.isEmpty ? loc("Risky content on other branches")
                    : comesBack.isEmpty ? loc("Not every branch was checked") : loc("Removed files still tracked by git"),
                trigger: loc("git checkout <branch>, git switch, git stash pop, git checkout -- ."),
                summary: summary, content: text, indicators: indicators.sorted { $0.severity > $1.severity },
                risk: elsewhere.isEmpty ? .high : max(worst, .high))
            finding.container = container
            return [finding] + stagingNote
        }

        /// Where an item was found, as shown to people. The same function and labels are used on both
        /// sides of every comparison, so translating them changes nothing in the logic.
        static let detachedLabel = loc("HEAD (detached)")
        /// Files beside HEAD that name commits git commands accept (git reset --hard ORIG_HEAD).
        static let pseudoRefs = ["ORIG_HEAD", "FETCH_HEAD", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "REBASE_HEAD", "AUTO_MERGE"]
        static let stagingLabel = loc("the staging area")

        static func label(for ref: String) -> String {
            if ref.hasPrefix("refs/heads/") { return loc("branch \(String(ref.dropFirst("refs/heads/".count)))") }
            if ref.hasPrefix("refs/remotes/") { return loc("remote branch \(String(ref.dropFirst("refs/remotes/".count)))") }
            if ref.hasPrefix("refs/tags/") { return loc("tag \(String(ref.dropFirst("refs/tags/".count)))") }
            if ref == "refs/stash" { return "stash@{0}" }
            return ref
        }

        /// The names of the loose refs in a folder ("refs/bisect/bad").
        static func refNames(under folder: URL) -> [String] {
            let fm = FileManager.default
            guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
            let base = comparablePath(folder)
            return walker.compactMap { item in
                guard let url = item as? URL, (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
                let path = comparablePath(url)
                return path.hasPrefix(base + "/") ? "refs/" + path.dropFirst(base.count + 1) : nil
            }
        }

        func currentRef() -> String? {
            let head = (try? String(contentsOf: shadow.appendingPathComponent("HEAD"), encoding: .utf8)) ?? ""
            guard head.hasPrefix("ref: ") else { return nil }
            return head.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func gitDirWorktreeRoot(layerRoot: URL, repoLabel: String) -> String {
            // ".git" → its parent; a bare repository has no work tree of its own.
            let parts = repoLabel.split(separator: "/")
            if parts.last?.lowercased() == ".git" { return parts.dropLast().joined(separator: "/") }
            return repoLabel
        }

        static func path(_ path: String, under root: String) -> String? {
            if root.isEmpty { return path }
            return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : nil
        }

        // MARK: Objects

        func rootTree(of oid: String) throws -> String? {
            var current = oid
            // Git peels tags of tags however deep they go (a chain of ten checks out like any tag), and
            // object ids cannot loop, so the bound is only a safety net.
            for _ in 0..<256 {
                guard let object = try catFile?.read(current, maxSize: 1024 * 1024) else { return nil }
                switch object.type {
                case "tree": return current
                case "commit", "tag":
                    let text = String(decoding: object.data, as: UTF8.self)
                    let key = object.type == "commit" ? "tree " : "object "
                    guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(key) }) else { return nil }
                    current = String(line.dropFirst(key.count))
                default:
                    return nil
                }
            }
            return nil
        }

        struct TreeEntry { let mode: String; let name: String; let oid: String }

        func entries(of tree: String) throws -> [TreeEntry] {
            guard let object = try catFile?.read(tree, maxSize: 64 * 1024 * 1024), object.type == "tree" else { return [] }
            let bytes = [UInt8](object.data)
            let idLength = hashLength / 2
            var result: [TreeEntry] = []
            var i = 0
            while i < bytes.count {
                guard let space = bytes[i...].firstIndex(of: 0x20), let nul = bytes[space...].firstIndex(of: 0) else { break }
                let mode = Session.canonicalMode(String(decoding: bytes[i..<space], as: UTF8.self))
                let name = String(decoding: bytes[(space + 1)..<nul], as: UTF8.self)
                let idStart = nul + 1
                guard idStart + idLength <= bytes.count else { break }
                let oid = bytes[idStart..<(idStart + idLength)].map { String(format: "%02x", $0) }.joined()
                result.append(TreeEntry(mode: mode, name: name, oid: oid))
                i = idStart + idLength
            }
            return result
        }

        /// The mode as git uses it (canon_mode in git's source): git reads the octal number, so a tree
        /// written with "040000" or "40755" is still a folder git checks out, and anything it does not
        /// recognise is a submodule. Comparing the text exactly would skip such a folder unread.
        static func canonicalMode(_ raw: String) -> String {
            guard let value = UInt32(raw, radix: 8) else { return raw }
            switch value & 0o170000 {
            case 0o100000: return value & 0o111 != 0 ? "100755" : "100644"
            case 0o120000: return "120000"
            case 0o040000: return "40000"
            default: return "160000"
            }
        }

        /// The entry at a path inside a tree ("" is the tree itself), or nil. A crafted tree can name the
        /// same path twice, and git checks out the later copy: such a path has no single entry (nil), so
        /// it is never taken to be the copy on disk.
        func entry(in tree: String, at path: String) throws -> TreeEntry? {
            var found = TreeEntry(mode: "40000", name: "", oid: tree)
            for part in path.split(separator: "/").map(String.init) {
                guard found.mode == "40000" else { return nil }
                let matches = try entries(of: found.oid).filter { $0.name == part }
                guard matches.count == 1 else { return nil }
                found = matches[0]
            }
            return found
        }

        /// How much the on-disk comparison may read for one repository before it gives up (and the
        /// items it has not confirmed are reported).
        struct DiskBudget { var entries = 20_000; var bytes: Int64 = 512 * 1024 * 1024 }

        /// Whether what git holds in this entry is already on disk at this path: a real folder holding
        /// each of its entries (other files beside them are the working-tree scan's), a link with the same
        /// target, or a regular file with the same contents. Nothing on the way may be a link, so nothing
        /// outside the project is read.
        func diskHolds(_ entry: TreeEntry, at path: String, under root: URL, budget: inout DiskBudget) throws -> Bool {
            budget.entries -= 1
            guard budget.entries >= 0 else { return false }
            let fm = FileManager.default
            var url = root
            let parts = path.split(separator: "/").map(String.init)
            for (index, part) in parts.enumerated() {
                guard part != "..", part != "." else { return false }
                url = url.appendingPathComponent(part)
                if index < parts.count - 1 {
                    guard (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory else { return false }
                }
            }
            guard let type = (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else { return false }
            switch entry.mode {
            case "40000":
                guard type == .typeDirectory else { return false }
                for child in try entries(of: entry.oid) {
                    guard try diskHolds(child, at: path.isEmpty ? child.name : path + "/" + child.name, under: root, budget: &budget) else { return false }
                }
                return true
            case "160000":
                // What fills a submodule comes later (git submodule update), from elsewhere: an empty
                // folder on disk says nothing about it.
                return false
            case "120000":
                guard type == .typeSymbolicLink, let target = try? fm.destinationOfSymbolicLink(atPath: url.path),
                      let object = try catFile?.read(entry.oid, maxSize: 4096) else { return false }
                return Data(target.utf8) == object.data
            default:
                guard type == .typeRegular, let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int64 else { return false }
                budget.bytes -= size
                guard budget.bytes >= 0, let oid = Session.blobID(of: url, size: size, sha256: hashLength == 64) else { return false }
                return oid == entry.oid
            }
        }

        /// The object id git gives a file's contents ("blob <size>\0" followed by the bytes).
        static func blobID(of url: URL, size: Int64, sha256: Bool) -> String? {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let header = Data("blob \(size)\u{0}".utf8)
            var read: Int64 = 0
            func feed(_ update: (Data) -> Void) -> Bool {
                update(header)
                while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    read += Int64(chunk.count)
                    update(chunk)
                }
                return read == size
            }
            if sha256 {
                var hasher = SHA256()
                guard feed({ hasher.update(data: $0) }) else { return nil }
                return hasher.finalize().map { String(format: "%02x", $0) }.joined()
            }
            var hasher = Insecure.SHA1()
            guard feed({ hasher.update(data: $0) }) else { return nil }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }

        /// Whether a tree holds a path, in any letter case (on a Mac, git writes .vscode where .VSCode was).
        func treeHasPath(_ tree: String, _ path: String) throws -> Bool {
            var current = tree
            let parts = path.split(separator: "/").map { $0.lowercased() }
            for (index, part) in parts.enumerated() {
                guard let entry = try entries(of: current).first(where: { $0.name.lowercased() == part }) else { return false }
                if index == parts.count - 1 { return true }
                guard entry.mode == "40000" else { return false }
                current = entry.oid
            }
            return false
        }

        /// Risky items in a tree, with paths relative to it. Cached per tree and depth.
        func riskyItems(tree: String, depth: Int, parent: String = "", grandparent: String = "") throws -> [Item] {
            // The parent's name matters only for .config/mise, .mvn and .github, and the grandparent's
            // only for .github/hooks and .github/instructions.
            let parents = [grandparent, parent].filter { !$0.isEmpty }
            let lowerParents = parents.map { $0.lowercased() }
            let context = lowerParents.first == ".github" || [".config", ".mvn", ".github"].contains(lowerParents.last ?? "")
                ? lowerParents.joined(separator: "/") : ""
            let key = "\(tree):\(depth):\(context)"
            if let cached = treeCache[key] { return cached }
            treeCache[key] = []   // a tree cannot contain itself, but be safe
            let list = try entries(of: tree)
            var items: [Item] = []
            if let shape = Session.folderShape(names: list.map { ($0.name, $0.mode == "40000") }) {
                items = [Item(path: "", reason: shape.0, severity: shape.1)]
                treeCache[key] = items
                return items
            }
            for entry in list {
                switch entry.mode {
                case "40000":
                    if let rule = Session.folderRule(entry.name, parents: parents) {
                        items.append(Item(path: entry.name + "/", reason: rule.0, severity: rule.1))
                    } else if entry.name.lowercased() == "mise",
                              try parent.lowercased() == ".config" || entries(of: entry.oid).contains(where: { $0.name.lowercased() == "config.toml" && $0.mode != "40000" }) {
                        let rule = Session.miseFolderRule()
                        items.append(Item(path: entry.name + "/", reason: rule.0, severity: rule.1))
                    } else {
                        for inner in try riskyItems(tree: entry.oid, depth: depth + 1, parent: entry.name, grandparent: parent) {
                            items.append(Item(path: entry.name + "/" + inner.path, reason: inner.reason, severity: inner.severity))
                        }
                    }
                case "160000":
                    // A submodule: its contents come from elsewhere, but `git submodule update` fills it in,
                    // from the submodule's git folder in the archive if there is one. One named like a tool's
                    // folder (.vscode, .husky) would make that commit's files live under that name.
                    if let rule = Session.folderRule(entry.name) {
                        items.append(Item(path: entry.name + "/", reason: loc("a submodule that git submodule update fills in as \(rule.0)"),
                                          severity: max(rule.1, .high)))
                    }
                default:
                    if let item = try fileItem(name: entry.name, mode: entry.mode, oid: entry.oid, depth: depth, parent: parent, parents: parents) {
                        items.append(item)
                    }
                }
            }
            treeCache[key] = items
            return items
        }

        /// Risky items among the staging area's paths.
        func riskyItems(paths: [(mode: String, oid: String, path: String)]) throws -> [Item] {
            var items: [Item] = []
            var flaggedFolders = Set<String>()
            // Folders, from the paths that sit inside them.
            var folders: [String: [(String, Bool)]] = [:]
            for entry in paths {
                let parts = entry.path.split(separator: "/").map(String.init)
                for i in 0..<parts.count {
                    let folder = parts[0..<i].joined(separator: "/")
                    let isDir = i < parts.count - 1
                    folders[folder, default: []].append((parts[i], isDir))
                }
            }
            for (folder, names) in folders {
                if !folder.isEmpty, let shape = Session.folderShape(names: names) {
                    items.append(Item(path: folder + "/", reason: shape.0, severity: shape.1)); flaggedFolders.insert(folder)
                } else if Session.isMiseFolder(folder, names: names) {
                    let rule = Session.miseFolderRule()
                    items.append(Item(path: folder + "/", reason: rule.0, severity: rule.1)); flaggedFolders.insert(folder)
                }
            }
            for entry in paths {
                let parts = entry.path.split(separator: "/").map(String.init)
                if let index = parts.dropLast().indices.first(where: { Session.folderRule(parts[$0], parents: Array(parts[..<$0])) != nil }) {
                    let folder = parts[0...index].joined(separator: "/")
                    if flaggedFolders.insert(folder).inserted, let rule = Session.folderRule(parts[index], parents: Array(parts[..<index])) {
                        items.append(Item(path: folder + "/", reason: rule.0, severity: rule.1))
                    }
                    continue
                }
                if flaggedFolders.contains(where: { entry.path.hasPrefix($0 + "/") }) { continue }
                if let item = try fileItem(name: parts.last ?? entry.path, mode: entry.mode, oid: entry.oid, depth: parts.count - 1,
                                           parent: parts.count >= 2 ? parts[parts.count - 2] : "", parents: Array(parts.dropLast())) {
                    let prefix = parts.dropLast().joined(separator: "/")
                    items.append(Item(path: prefix.isEmpty ? item.path : prefix + "/" + item.path, reason: item.reason, severity: item.severity))
                }
            }
            return items
        }

        /// The staging area's entries; nil when there is an index git could not read here (a file git
        /// itself may still read, so it is not taken to be empty).
        func stagedEntries() throws -> [(mode: String, oid: String, path: String)]? {
            guard FileManager.default.fileExists(atPath: shadow.appendingPathComponent("index").path) else { return [] }
            guard let data = try? gitOutput(["--work-tree=\(emptyTree.path)", "ls-files", "-s", "-z"]) else { return nil }
            return data.split(separator: 0).compactMap { record in
                let text = String(decoding: record, as: UTF8.self)
                guard let tab = text.firstIndex(of: "\t") else { return nil }
                let meta = text[..<tab].split(separator: " ")
                guard meta.count >= 2 else { return nil }
                return (String(meta[0]), String(meta[1]), String(text[text.index(after: tab)...]))
            }
        }

        /// A folder that is itself a git repository or a Python environment, from the names inside it.
        static func folderShape(names: [(String, Bool)]) -> (String, RiskLevel)? {
            let files = Set(names.filter { !$0.1 }.map { $0.0 })
            let dirs = Set(names.filter { $0.1 }.map { $0.0 })
            if files.contains("HEAD") && (dirs.contains("objects") || dirs.contains("refs") || files.contains("commondir")) {
                return (loc("a git repository folder: git commands run inside it would use its own config and hooks"), .critical)
            }
            if files.contains("pyvenv.cfg") || dirs.contains("conda-meta") {
                return (LoopholeCatalogue.get("python-venv").title, .high)
            }
            return nil
        }

        /// A folder mise reads settings from: .config/mise, or any folder called mise holding config.toml.
        static func isMiseFolder(_ path: String, names: [(String, Bool)]) -> Bool {
            let parts = path.lowercased().split(separator: "/")
            guard parts.last == "mise" else { return false }
            return (parts.count >= 2 && parts[parts.count - 2] == ".config") || names.contains { !$0.1 && $0.0.lowercased() == "config.toml" }
        }

        static func miseFolderRule() -> (String, RiskLevel) {
            let rule = ToolRule.miseFolder
            let loophole = LoopholeCatalogue.get(rule.loophole)
            return (loophole.title + " — " + rule.trigger, loophole.severity >= .high ? .high : .caution)
        }

        static func folderRule(_ name: String, parents: [String] = []) -> (String, RiskLevel)? {
            if Scanner.projectHookFolders.contains(name.lowercased()) {
                return (loc("a hook folder: its files become live hooks once core.hooksPath points at it"), .high)
            }
            guard let rule = ToolRule.match(name: name, isDirectory: true, parents: parents) else { return nil }
            let loophole = LoopholeCatalogue.get(rule.loophole)
            return (loophole.title + " — " + rule.trigger, loophole.severity >= .high ? .high : .caution)
        }

        func fileItem(name: String, mode: String, oid: String, depth: Int, parent: String = "", parents: [String] = []) throws -> Item? {
            if let rule = ToolRule.match(name: name, isDirectory: false, parents: parents) {
                let loophole = LoopholeCatalogue.get(rule.loophole)
                return Item(path: name, reason: loophole.title + " — " + rule.trigger, severity: loophole.severity >= .high ? .high : .caution)
            }
            if mode == "120000" {
                guard let object = try catFile?.read(oid, maxSize: 4096) else { return nil }
                let target = String(decoding: object.data, as: UTF8.self)
                // A link named like a tool folder (.vscode -> docs/cfg) makes what it points at live.
                if let (reason, severity) = Session.folderRule(name) {
                    return Item(path: name, reason: loc("a link to \(target) that tools will use as \(reason)"), severity: max(severity, .high))
                }
                if Session.linkEscapes(target, depth: depth) {
                    let secret = Heuristics.analyse(target).contains { $0.ruleID == "credentials" }
                    return Item(path: name, reason: loc("a link to \(target), outside the project"), severity: secret ? .critical : .high)
                }
                return nil
            }
            // pnpm-workspace.yaml is only risky for some of its settings, so it is read (it is small).
            if Scanner.isPnpmWorkspace(name.lowercased()),
               let object = try catFile?.read(oid, maxSize: 1024 * 1024), object.type == "blob",
               !Scanner.pnpmWorkspaceRiskyLines(TextSanitiser.decode(object.data).text).isEmpty {
                return Item(path: name, reason: LoopholeCatalogue.get("package-manager-config").title + " — " + loc("pnpm install and every pnpm command"),
                            severity: .high)
            }
            // A .bundle/config is only risky when it names a gem mirror.
            if Scanner.isBundlerConfig(name.lowercased(), parent: parent),
               let object = try catFile?.read(oid, maxSize: 1024 * 1024), object.type == "blob",
               !Scanner.bundlerConfigRiskyLines(TextSanitiser.decode(object.data).text).isEmpty {
                return Item(path: name, reason: LoopholeCatalogue.get("package-manager-config").title + " — " + loc("bundle install, or opening the folder in VS Code with Ruby LSP"),
                            severity: .high)
            }
            // package.json install scripts, and Gradle and Maven wrappers that fetch the build tool from
            // elsewhere: what switching branch and then installing or opening the project would run.
            if let item = try buildFileItem(name: name, oid: oid, parent: parent, depth: depth) { return item }
            if let verdict = try blobVerdict(name: name, oid: oid) {
                return Item(path: name, reason: verdict.0, severity: verdict.1)
            }
            return nil
        }

        func buildFileItem(name: String, oid: String, parent: String, depth: Int = 0) throws -> Item? {
            let lower = name.lowercased()
            // Installed packages (vendor/<vendor>/<package>/composer.json) sit three folders down; their
            // scripts never run. The project's own composer.json is at the top or in a subproject.
            if lower == "composer.json" && depth > 2 { return nil }
            if Scanner.isToolchainFile(lower, parent: parent) {
                guard let object = try catFile?.read(oid, maxSize: 1024 * 1024), object.type == "blob" else { return nil }
                let found = Scanner.toolchainIndicators(lower, text: TextSanitiser.decode(object.data).text)
                guard !found.isEmpty else { return nil }
                return Item(path: name, reason: LoopholeCatalogue.get("toolchain-source").title + " — " + found.map(\.title).joined(separator: "; "),
                            severity: found.contains { $0.severity == .critical } ? .critical : .high)
            }
            // Linter settings that load code; plugins are only recognised by path, as the project's
            // modules on that branch are not looked up.
            if Scanner.isLinterConfig(lower), let object = try catFile?.read(oid, maxSize: 1024 * 1024), object.type == "blob" {
                let found = Scanner.linterIndicators(lower, text: TextSanitiser.decode(object.data).text)
                if !found.isEmpty {
                    return Item(path: name, reason: LoopholeCatalogue.get("linter-plugins").title + " — " + found.map(\.title).joined(separator: "; "),
                                severity: .high)
                }
            }
            let isMaven = lower == "maven-wrapper.properties" || (parent.lowercased() == ".mvn" && ["jvm.config", "maven.config"].contains(lower))
            // Any letter case: on a Mac or Windows, npm and Composer open Package.json as package.json.
            guard lower == "package.json" || lower == "composer.json" || lower == "gradle-wrapper.properties" || isMaven,
                  let object = try catFile?.read(oid, maxSize: 64 * 1024 * 1024), object.type == "blob" else { return nil }
            if lower == "package.json" {
                return Session.packageReason(object.data).map { Item(path: name, reason: $0, severity: .high) }
            }
            if lower == "composer.json" {
                return Session.composerReason(object.data).map { Item(path: name, reason: $0, severity: .high) }
            }
            let text = TextSanitiser.decode(object.data).text
            if lower == "gradle-wrapper.properties" {
                guard let distribution = Scanner.unofficialGradleDistribution(text) else { return nil }
                return Item(path: name, reason: loc("a Gradle wrapper that downloads Gradle from \(distribution.value) — importing the project in IntelliJ or Android Studio, or running ./gradlew"),
                            severity: .critical)
            }
            let found = Scanner.mavenIndicators(text, isWrapper: lower == "maven-wrapper.properties")
            guard !found.isEmpty else { return nil }
            return Item(path: name, reason: LoopholeCatalogue.get("maven-config").title + " — " + found.map(\.title).joined(separator: "; "),
                        severity: found.contains { $0.severity == .critical } ? .critical : .high)
        }

        /// How a package.json's install-time triggers are described. The copy on disk is described the
        /// same way, so a branch whose triggers are the same as on disk is not reported.
        static func packageReason(_ data: Data) -> String? {
            let triggers = Scanner.packageInstallTriggers(data)
            guard !triggers.isEmpty else { return nil }
            let shown = triggers.map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }.joined(separator: "; ")
            return loc("package.json that runs these on npm, yarn or pnpm install: \(shown)")
        }

        /// How a composer.json's install-time commands are described, compared with the copy on disk
        /// in the same way as package.json.
        static func composerReason(_ data: Data) -> String? {
            let triggers = Scanner.composerInstallTriggers(data).filter { !$0.hasPrefix("allow-plugins: ") || $0 == "allow-plugins: true" }
            guard !triggers.isEmpty else { return nil }
            let shown = triggers.map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }.joined(separator: "; ")
            return loc("composer.json that runs these on composer install or update: \(shown)")
        }

        static func linkEscapes(_ target: String, depth: Int) -> Bool {
            if target.hasPrefix("/") || target.hasPrefix("~") || target.contains("$") { return true }
            var level = depth
            for part in target.split(separator: "/") {
                if part == ".." { level -= 1; if level < 0 { return true } } else if part != "." { level += 1 }
            }
            return false
        }

        /// Whether a file is an archive (by name or contents) holding anything GitStrip would remove.
        func blobVerdict(name: String, oid: String) throws -> (String, RiskLevel)? {
            if let cached = blobVerdicts[oid] { return cached }
            var verdict: (String, RiskLevel)?
            defer { blobVerdicts[oid] = verdict }
            let namedArchive = ArchiveTool.suffix(of: URL(fileURLWithPath: name)) != nil
            guard namedArchive || blobBudget > 0 else { return nil }
            guard let size = try catFile?.size(oid), size > 0, size <= limits.maxBlobSize else {
                if namedArchive { verdict = (loc("an archive too large to check here"), .high) }
                return verdict
            }
            // Read the start first: most files are rejected from their first bytes.
            guard let head = try catFile?.read(oid, maxSize: size) else { return nil }
            blobBudget -= head.data.count
            guard let signature = Session.archiveSuffix(head.data) else { return nil }
            guard scanArchives, archivesOpened < limits.maxArchives else {
                verdict = (loc("an archive (\(signature)) GitStrip did not open here"), .high)
                return verdict
            }
            archivesOpened += 1
            let fm = FileManager.default
            let folder = shadow.deletingLastPathComponent().appendingPathComponent("archive-\(archivesOpened)", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = folder.appendingPathComponent("blob" + signature)
            try head.data.write(to: file)
            defer { try? fm.removeItem(at: folder) }
            do {
                let workspace = try Workspace(source: file, scanHistory: false)
                defer { workspace.cleanUp() }
                let report = try workspace.scanAll()
                let serious = report.strippable
                if serious.isEmpty { return nil }
                let worst = serious.map(\.risk).max() ?? .caution
                let kinds = Set(serious.map { LoopholeCatalogue.get($0.loopholeID).title }).sorted().prefix(4).joined(separator: "; ")
                verdict = (loc("an archive (\(signature)) holding \(serious.count) item(s) GitStrip would remove: \(kinds)"), worst >= .high ? .critical : .high)
            } catch {
                verdict = (loc("an archive (\(signature)) that could not be checked"), .high)
            }
            return verdict
        }

        static func archiveSuffix(_ data: Data) -> String? {
            let b = [UInt8](data.prefix(512))
            func starts(_ sig: [UInt8], at offset: Int = 0) -> Bool { b.count >= offset + sig.count && Array(b[offset..<(offset + sig.count)]) == sig }
            if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) { return ".zip" }
            if starts([0x1F, 0x8B]) { return ".tar.gz" }
            if starts([0x42, 0x5A, 0x68]) { return ".tar.bz2" }
            if starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return ".tar.xz" }
            if starts([0x28, 0xB5, 0x2F, 0xFD]) { return ".tar.zst" }
            if starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return ".7z" }
            if starts([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) { return ".rar" }
            if starts(Array("ustar".utf8), at: 257) { return ".tar" }
            return nil
        }
    }

    // MARK: - cat-file

    /// One long-running `git cat-file --batch`, asked for one object at a time.
    final class CatFile {
        let process = Process()
        let input: FileHandle
        let output: FileHandle
        var buffer = Data()

        struct Object { let type: String; let data: Data }

        init(git: URL, arguments: [String], environment: [String: String], directory: URL) throws {
            process.executableURL = git
            process.arguments = arguments
            process.environment = environment
            process.currentDirectoryURL = directory
            let inPipe = Pipe(), outPipe = Pipe()
            process.standardInput = inPipe
            process.standardOutput = outPipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            Housekeeping.track(process)
            input = inPipe.fileHandleForWriting
            output = outPipe.fileHandleForReading
        }

        func close() {
            try? input.close()
            if process.isRunning { process.terminate() }
            Housekeeping.untrack(process)
        }

        private func fill(_ count: Int) throws {
            // availableData returns whatever the pipe holds (waiting only until there is something).
            // read(upToCount:) would wait for the full count, which a short reply never reaches.
            while buffer.count < count {
                let more = output.availableData
                guard !more.isEmpty else { throw GitError(message: loc("git cat-file stopped")) }
                buffer.append(more)
            }
        }

        private func readLine() throws -> String {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                    buffer.removeSubrange(buffer.startIndex...newline)
                    return line
                }
                try fill(buffer.count + 1)
            }
        }

        private var sizes: [String: Int] = [:]

        func size(_ oid: String) throws -> Int? {
            if let known = sizes[oid] { return known }
            // --batch gives the size in its header; read the object once and remember it.
            _ = try read(oid, maxSize: 0)
            return sizes[oid]
        }

        /// The object's type and contents, or nil if it is missing or larger than maxSize (then only its size is recorded).
        func read(_ oid: String, maxSize: Int) throws -> Object? {
            guard oid.allSatisfy(\.isHexDigit), !oid.isEmpty else { return nil }
            try input.write(contentsOf: Data((oid + "\n").utf8))
            let header = try readLine().split(separator: " ")
            guard header.count == 3, let size = Int(header[2]) else { return nil }   // "<oid> missing"
            sizes[oid] = size
            try fill(size + 1)
            let body = buffer.prefix(size)
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + size + 1))
            return size <= maxSize ? Object(type: String(header[1]), data: Data(body)) : nil
        }
    }

    // MARK: - Helpers

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func relative(_ url: URL, to root: URL) -> String {
        let path = comparablePath(url), rootPath = comparablePath(root)
        return path.hasPrefix(rootPath + "/") ? String(path.dropFirst(rootPath.count + 1)) : url.lastPathComponent
    }
}
