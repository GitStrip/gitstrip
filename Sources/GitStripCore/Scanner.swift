import Foundation

/// Walks a folder (an extracted archive or a project on disk) and finds everything that git, editors,
/// AI assistants, package managers or the project's own code could run, or use to hide code.
/// Nothing is executed and symbolic links are never followed out of the folder.
///
/// Every finding names a `LoopholeCatalogue` entry. To add a new check, see CONTRIBUTING.md.
public final class Scanner {
    private let root: URL
    private let rootPath: String
    private let container: String
    private let fm = FileManager.default
    private var findings: [Finding] = []
    private var seenPaths = Set<String>()
    private var samplePaths: [URL] = []
    private var gitDirs: [URL] = []

    static let maxSourceFiles = 20_000
    static let maxSourceBytes = 1024 * 1024

    /// - Parameter container: the archive chain this folder came from, for display.
    public static func scan(root: URL, container: String = "") throws -> ScanReport {
        try Scanner(root: root, container: container).run()
    }

    private init(root: URL, container: String) {
        let resolved = canonicalURL(root)
        self.root = resolved
        self.rootPath = comparablePath(resolved)
        self.container = container
    }

    // MARK: - Walk

    private func run() throws -> ScanReport {
        guard isDirectory(root) else { throw GitStripError.notAFolder(root.path) }

        var projectHookDirs: [URL] = []
        var packageFiles: [URL] = []
        var composerFiles: [URL] = []
        var toolchainFiles: [URL] = []
        var linterFiles: [URL] = []
        var lockFiles: [URL] = []
        var gitmodules: [URL] = []
        var gitLinkFiles: [URL] = []
        var toolItems: [(URL, ToolRule)] = []
        var bundles: [URL] = []
        var contentFiles: [URL] = []
        var skippedDirs: [URL] = []
        var buildFiles: [URL] = []
        var gradleWrappers: [URL] = []
        var mavenFiles: [URL] = []
        var pnpmWorkspaces: [URL] = []
        var bundlerConfigs: [URL] = []
        var fileCount = 0
        var bundlerOutputDirs: [String] = []

        // A bare repository unpacked without a folder around it (HEAD, config, hooks and objects at the
        // top): git run in that folder finds it and uses its config and hooks.
        if isGitDirectory(root) { gitDirs.append(root); ScanProgress.read("./") }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                         errorHandler: { _, _ in true }) else {
            throw GitStripError.notAFolder(root.path)
        }

        // FileManager's enumerator never follows symbolic links into other folders.
        for case let url as URL in walker {
            // Free each entry's temporary path strings as it goes (see drainingTemporaries).
            Scanner.drainingTemporaries {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let name = url.lastPathComponent
                let lower = name.lowercased()
                let insideGit = isInsideGitDirectory(url)
                let parents = relative(url).split(separator: "/").dropLast().map(String.init)
                // node_modules and build output are reported as one item each; their files are not checked one by one.
                let inNodeModules = url.deletingLastPathComponent().pathComponents.contains {
                    $0 == "node_modules" || ToolRule.buildOutputFolders.contains($0.lowercased())
                } || bundlerOutputDirs.contains { comparablePath(url).hasPrefix($0 + "/") }

                if values?.isSymbolicLink == true {
                    fileCount += 1
                    if lower == ".git" { addGitFolderSymlink(url) } else if !insideGit { checkProjectSymlink(url) }
                    // A link inside the project with a name tools look for (.vscode -> docs/cfg, .envrc -> notes.txt,
                    // .husky -> assets/h, package.json -> x.json). Editors, direnv, git and npm follow links, so
                    // what it points at is live under that name, while the target looks like an ordinary file.
                    if !insideGit && !inNodeModules, let target = linkTargetInside(url) {
                        let targetIsDir = isDirectory(target)
                        if let rule = ToolRule.match(name: name, isDirectory: targetIsDir, parents: parents) {
                            toolItems.append((url, rule))
                            ScanProgress.caught(relative(url))
                        } else if targetIsDir && Scanner.projectHookFolders.contains(lower) {
                            projectHookDirs.append(target)
                        } else if !targetIsDir {
                            if lower == "package.json" { packageFiles.append(target) }
                            if lower == "composer.json" { composerFiles.append(target) }
                            if Scanner.isEditorBuildFile(lower) { buildFiles.append(target) }
                            if lower == "gradle-wrapper.properties" { gradleWrappers.append(target) }
                        }
                    }
                    return
                }

                if !insideGit, let reason = Scanner.deceptiveName(name) {
                    addDeceptiveName(url, reason: reason)
                    if values?.isDirectory == true { walker.skipDescendants(); skippedDirs.append(url) }
                    return
                }
                if !insideGit && (lower == "__macosx" || (name.hasPrefix("._") && values?.isDirectory != true)) {
                    addMetadata(url)
                    if values?.isDirectory == true { walker.skipDescendants(); skippedDirs.append(url) }
                    return
                }

                if values?.isDirectory == true {
                    if isGitDirectory(url) { gitDirs.append(url); ScanProgress.read(relative(url) + "/"); return }
                    if insideGit || inNodeModules { return }
                    if Scanner.projectHookFolders.contains(lower) { projectHookDirs.append(url); ScanProgress.caught(relative(url)) }
                    if ["dist", "build", "out"].contains(lower), isBundlerOutput(url) {
                        bundlerOutputDirs.append(comparablePath(url))
                        toolItems.append((url, ToolRule.buildOutput))
                        return
                    }
                    if let rule = ToolRule.match(name: name, isDirectory: true, parents: parents) ?? (isPythonEnvironment(url) ? ToolRule.pythonEnvironment : nil)
                        ?? (isMiseFolder(url) ? ToolRule.miseFolder : nil) {
                        toolItems.append((url, rule))
                        let walkedThrough = rule.loophole == "node-modules" || rule.loophole == "build-output"
                        if !walkedThrough { ScanProgress.caught(relative(url)) }
                        if !walkedThrough { walker.skipDescendants(); skippedDirs.append(url) }
                    } else if ["app", "scptd", "workflow", "mpkg", "pkg"].contains(url.pathExtension.lowercased()) {
                        bundles.append(url)
                        walker.skipDescendants()
                        skippedDirs.append(url)
                    }
                    return
                }

                fileCount += 1
                ScanProgress.read(relative(url))
                if lower == ".git" || (lower == "commondir" && isGitDirectory(url.deletingLastPathComponent())) {
                    gitLinkFiles.append(url)
                }
                if insideGit || inNodeModules { return }
                // Any letter case: on a Mac or Windows, npm and Composer open Package.json as package.json.
                if lower == "package.json" { packageFiles.append(url) }
                // Composer runs only the scripts of the composer.json it is run beside, never those of installed packages.
                if lower == "composer.json" && !parents.contains(where: { $0.lowercased() == "vendor" }) { composerFiles.append(url) }
                if Scanner.isEditorBuildFile(lower) { buildFiles.append(url) }
                if lower == "gradle-wrapper.properties" { gradleWrappers.append(url) }
                if Scanner.isMavenSettingsFile(url) { mavenFiles.append(url) }
                if Scanner.isPnpmWorkspace(lower) { pnpmWorkspaces.append(url) }
                if Scanner.isBundlerConfig(lower, parent: parents.last ?? "") { bundlerConfigs.append(url) }
                if Scanner.isToolchainFile(lower, parent: parents.last ?? "") { toolchainFiles.append(url) }
                if Scanner.isDependencySourceFile(lower) { lockFiles.append(url) }
                if Scanner.isLinterConfig(lower) { linterFiles.append(url) }
                if name == ".gitmodules" { gitmodules.append(url) }
                if let rule = ToolRule.match(name: name, isDirectory: false, parents: parents) {
                    toolItems.append((url, rule))
                    ScanProgress.caught(relative(url))
                } else {
                    contentFiles.append(url)
                }
            }
        }

        // Folders removed as a whole are not scanned file by file, but a git folder hidden inside one
        // must still be found: if the user keeps the folder, its hooks must not survive.
        for dir in skippedDirs {
            guard let inner = fm.enumerator(at: dir, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in inner {
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true {
                    if url.lastPathComponent.lowercased() == ".git" { addGitFolderSymlink(url) }
                    continue
                }
                if values?.isDirectory == true, isGitDirectory(url) {
                    gitDirs.append(url)
                    inner.skipDescendants()
                } else if values?.isDirectory != true, url.lastPathComponent.lowercased() == ".git" {
                    gitLinkFiles.append(url)
                }
            }
        }

        // A worktree's `commondir`, or a `.git` file, can name a folder inside the project that has
        // no HEAD of its own. Git still takes hooks and config from it, so it is a git folder too.
        var queue = gitDirs.map { $0.appendingPathComponent("commondir") } + gitLinkFiles
        while let pointer = queue.popLast() {
            for target in pointedGitDirectories(pointer) where !gitDirs.contains(where: { comparablePath($0) == comparablePath(target) }) {
                gitDirs.append(target)
                queue.append(target.appendingPathComponent("commondir"))
            }
        }

        // Order matters: the first check to claim a path owns it (seenPaths).
        for gitDir in gitDirs { scanGitDirectory(gitDir) }
        for file in gitLinkFiles { scanGitLink(file) }
        for dir in projectHookDirs {
            for file in files(in: dir) where ![".gitignore", "readme.md", "readme"].contains(file.lastPathComponent.lowercased())
                                         && !file.lastPathComponent.hasSuffix(".sample") {
                addHookFinding(kind: .projectHook, loophole: "project-hook-folder", url: file, repository: "", baseline: .caution)
            }
        }
        for (url, rule) in toolItems { addToolFinding(url, rule: rule) }
        for bundle in bundles { addBundleFinding(bundle) }
        for file in gradleWrappers { scanGradleWrapper(file) }
        for file in mavenFiles { scanMavenSettings(file) }
        for file in pnpmWorkspaces { scanPnpmWorkspace(file) }
        for file in bundlerConfigs { scanBundlerConfig(file) }
        for file in toolchainFiles { scanToolchainFile(file) }
        for file in linterFiles { scanLinterConfig(file) }
        var sourcesChecked = 0
        var sourcesSkipped: [URL] = []
        // Files nearest the top first: thousands of filler files deep in the tree must not use up the
        // source checks before the project's own code is reached.
        // Each depth is worked out once: counting path parts inside the comparison made millions of
        // temporary arrays on a large folder.
        var depths: [Int] = []
        Scanner.drainingTemporaries { depths = contentFiles.map { $0.pathComponents.count } }
        let byDepth = contentFiles.indices.sorted { (depths[$0], $0) < (depths[$1], $1) }.map { contentFiles[$0] }
        let pending = byDepth.filter { !seenPaths.contains(comparablePath($0)) }
        // The files are checked on every core at once; findings are then added in the same order as
        // before, so the report doesn't depend on which file finished first.
        // First each file's verdict, and the finding for any file whose contents are flagged.
        let verdicts: [(verdict: ContentInspector.Verdict, finding: Finding?)] = Scanner.parallelMap(pending.count) { i in
            let file = pending[i]
            let verdict = ContentInspector.inspect(file, size: fileSize(file), isExecutable: isExecutable(file))
            return (verdict, verdict.hits.isEmpty ? nil : makeContentFinding(file, hits: verdict.hits))
        }
        // Then, in order, which source files get the malware-pattern check (the nearest the top first,
        // up to the limit).
        var toCheck: [Int] = []
        var claimed = seenPaths
        for (i, file) in pending.enumerated() where !claimed.contains(comparablePath(file)) {
            if verdicts[i].finding != nil {
                claimed.insert(comparablePath(file))
            } else if verdicts[i].verdict.hits.isEmpty && verdicts[i].verdict.treatAsSource {
                if sourcesChecked < Scanner.maxSourceFiles {
                    sourcesChecked += 1
                    toCheck.append(i)
                } else {
                    sourcesSkipped.append(file)
                }
            }
        }
        let sourceFindings = Scanner.parallelMap(toCheck.count) { makeSourceFinding(pending[toCheck[$0]]) }
        var sourceFinding: [Int: Finding] = [:]
        for (n, i) in toCheck.enumerated() { if let f = sourceFindings[n] { sourceFinding[i] = f } }
        for (i, file) in pending.enumerated() where !seenPaths.contains(comparablePath(file)) {
            guard let finding = verdicts[i].finding ?? sourceFinding[i] else { continue }
            seenPaths.insert(comparablePath(file))
            findings.append(finding)
        }
        if !sourcesSkipped.isEmpty { addSourcesNotChecked(sourcesSkipped) }
        for file in packageFiles { scanPackageJSON(file) }
        for file in lockFiles + packageFiles + composerFiles { scanDependencySources(file) }
        for file in composerFiles { scanComposerJSON(file) }
        for file in gitmodules { scanGitmodules(file) }
        scanEditorBuilds(buildFiles)

        for i in findings.indices { findings[i].container = container }
        return ScanReport(
            root: root,
            findings: findings.sorted(by: Scanner.order),
            repositories: gitDirs.map(relative).sorted(),
            gitDirectories: gitDirs,
            inertSamplePaths: samplePaths,
            nestedArchives: [],
            scannedFileCount: fileCount)
    }

    static func order(_ a: Finding, _ b: Finding) -> Bool {
        let rank: [FindingCategory: Int] = [.git: 0, .content: 1, .tooling: 2, .readOnly: 3]
        if a.category != b.category { return rank[a.category]! < rank[b.category]! }
        if a.risk != b.risk { return a.risk > b.risk }
        return a.location.localizedStandardCompare(b.location) == .orderedAscending
    }

    // MARK: - Git directories

    /// Folders that projects use to keep hooks in the working tree.
    public static let projectHookFolders: Set<String> = [".husky", ".githooks", ".git-hooks", "githooks", ".hooks", "git-hooks"]

    private func isInsideGitDirectory(_ url: URL) -> Bool {
        let path = comparablePath(url)
        return url.deletingLastPathComponent().pathComponents.contains { $0.lowercased() == ".git" }
            || gitDirs.contains { dir in
                let dirPath = comparablePath(dir)
                guard path.hasPrefix(dirPath + "/") else { return false }
                // When the top folder is the git folder, only git's own files are inside it; the rest
                // of the project beside them is still checked.
                guard dirPath == rootPath else { return true }
                let first = path.dropFirst(rootPath.count + 1).split(separator: "/").first.map { $0.lowercased() } ?? ""
                return Scanner.gitFolderEntries.contains(first)
            }
    }

    /// What a git folder holds, for a project whose top folder is a git folder.
    static let gitFolderEntries: Set<String> = [
        "head", "config", "config.worktree", "hooks", "objects", "refs", "logs", "info", "packed-refs", "index",
        "description", "fetch_head", "orig_head", "merge_head", "cherry_pick_head", "revert_head", "rebase_head",
        "auto_merge", "commondir", "shallow", "modules", "worktrees", "branches", "reftable", "rebase-merge",
        "rebase-apply", "sequencer", "lfs",
    ]

    /// A `.git` folder (any case: the Mac's file system ignores case, and so does git on it),
    /// a bare repository, or a submodule's git folder under `.git/modules/`.
    /// Lenient on purpose: git accepts a HEAD that is a symbolic link, `objects` or `refs` that are links,
    /// and worktree folders that hold only HEAD and `commondir`. Treating one extra folder as a git
    /// folder only means its hooks are emptied; missing one means its hooks survive.
    private func isGitDirectory(_ url: URL) -> Bool {
        if url.lastPathComponent.lowercased() == ".git" { return true }
        let head = url.appendingPathComponent("HEAD")
        guard exists(head), let kind = gitHEADKind(head) else { return false }
        guard ["objects", "refs", "commondir"].contains(where: { exists(url.appendingPathComponent($0)) }) else { return false }
        // A reflog folder (.git/logs) has a HEAD git would also accept, next to logs/refs. It only
        // matters if someone has put a config or hooks beside it.
        if kind == .reflog { return ["config", "hooks"].contains { exists(url.appendingPathComponent($0)) } }
        return true
    }

    enum HEADKind { case head, reflog }

    /// Whether git would accept this file as HEAD (setup.c, validate_headref): a link into refs/,
    /// "ref:" followed by a refs/ name, or a file that merely *starts* with a 40- or 64-digit object id.
    /// Git ignores anything after the id, so "<id>junk" is a valid HEAD; requiring an exact id
    /// would let a git folder hide from the scan.
    func gitHEADKind(_ head: URL) -> HEADKind? {
        if let target = try? fm.destinationOfSymbolicLink(atPath: head.path) { return target.hasPrefix("refs/") ? .head : nil }
        guard let handle = try? FileHandle(forReadingFrom: head) else { return nil }
        defer { try? handle.close() }
        let bytes = [UInt8]((try? handle.read(upToCount: 512)) ?? Data())
        if bytes.starts(with: Array("ref:".utf8)) {
            let rest = bytes.dropFirst(4).drop { $0 == 0x20 || (0x09...0x0D).contains($0) }
            return rest.starts(with: Array("refs/".utf8)) ? .head : nil
        }
        func isHex(_ b: UInt8) -> Bool { (0x30...0x39).contains(b) || (0x61...0x66).contains(b) || (0x41...0x46).contains(b) }
        let hexRun = bytes.prefix { isHex($0) }.count
        guard hexRun >= 40 else { return nil }
        // "<old id> <new id> name <email> …" is a reflog line, not a HEAD a person would write.
        let second = bytes.dropFirst(hexRun)
        if second.first == 0x20, second.dropFirst().prefix(while: isHex).count >= 40 { return .reflog }
        return .head
    }

    /// Whether anything (file, folder or link, even a broken one) is at this path.
    private func exists(_ url: URL) -> Bool { attributes(url) != nil }

    private func scanGitDirectory(_ gitDir: URL) {
        let repo = relative(gitDir)

        // Hooks: a link is replaced by an empty folder; files are removed one by one.
        let hooksDir = gitDir.appendingPathComponent("hooks")
        if isSymlink(hooksDir) {
            addHooksFolderSymlink(hooksDir, repository: repo)
        } else {
            for file in files(in: hooksDir) {
                if file.lastPathComponent.hasSuffix(".sample") && !isSymlink(file) {
                    samplePaths.append(file)
                } else {
                    addHookFinding(kind: .gitHook, loophole: isSymlink(file) ? "git-hooks-symlink" : "git-hook",
                                   url: file, repository: repo, baseline: .caution)
                }
            }
        }

        // Any other link anywhere in the git folder.
        let hooksPath = comparablePath(hooksDir)
        if let walker = fm.enumerator(at: gitDir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [],
                                      errorHandler: { _, _ in true }) {
            for case let url as URL in walker where isSymlink(url) {
                let path = comparablePath(url)
                if path == hooksPath || path.hasPrefix(hooksPath + "/") { continue }
                addGitSymlink(url, repository: repo)
            }
        }

        // Config, config.worktree and included files.
        let config = gitDir.appendingPathComponent("config")
        if isRegularFile(config) { scanConfigFile(config, gitDir: gitDir, loophole: "git-config", depth: 0) }
        var worktreeConfigs = [gitDir.appendingPathComponent("config.worktree")]
        if let names = try? fm.contentsOfDirectory(atPath: gitDir.appendingPathComponent("worktrees").path) {
            worktreeConfigs += names.map { gitDir.appendingPathComponent("worktrees/\($0)/config.worktree") }
        }
        for file in worktreeConfigs where isRegularFile(file) {
            scanConfigFile(file, gitDir: gitDir, loophole: "git-config-worktree", depth: 0)
        }

        for name in ["objects/info/alternates", "objects/info/http-alternates"] {
            let file = gitDir.appendingPathComponent(name)
            guard isRegularFile(file) else { continue }
            addSimple(kind: .gitOther, loophole: "git-alternates", action: .delete, url: file, name: file.lastPathComponent,
                      repository: repo, trigger: loc("any git command that reads history"),
                      summary: loc("Makes git read objects from another folder, so the history you see may not be what is in the archive. Stripping deletes it."),
                      content: TextSanitiser.decode(readPrefix(file)).text, risk: .caution)
        }

        // An interrupted rebase, cherry-pick or revert. `git status` tells you to run
        // `git rebase --continue`, which carries out the saved to-do list — and an `exec` line in it
        // runs a shell command. A downloaded project has no reason to be half-way through one.
        for name in ["rebase-merge", "rebase-apply", "sequencer"] {
            let dir = gitDir.appendingPathComponent(name)
            guard isDirectory(dir) || isSymlink(dir), seenPaths.insert(comparablePath(dir)).inserted else { continue }
            var text = ""
            for todo in files(in: dir) where !isSymlink(todo) {
                let base = todo.lastPathComponent
                guard ["git-rebase-todo", "git-rebase-todo.backup", "todo", "done", "abort-safety", "head-name", "onto"].contains(base) else { continue }
                text += "───── \(relative(todo)) ─────\n" + TextSanitiser.decode(readPrefix(todo)).text + "\n"
            }
            if text.isEmpty { text = loc("(\(name) holds no readable to-do list)") + "\n" }
            let decoded = TextSanitiser.decode(Data(text.utf8))
            let execLines = decoded.text.components(separatedBy: "\n").enumerated().compactMap { index, line -> Int? in
                let word = line.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.lowercased() }
                return word == "exec" || word == "x" ? index + 1 : nil
            }
            var indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
            if !execLines.isEmpty {
                indicators.insert(Indicator(ruleID: "sequencer-exec", title: loc("The saved to-do list runs shell commands (exec)"),
                                            detail: loc("git rebase --continue runs each exec line as a shell command, as you."),
                                            severity: .critical, lines: execLines), at: 0)
            }
            findings.append(Finding(
                kind: .gitOther, loophole: "git-sequencer-state", action: .delete,
                relativePath: relative(dir), absolutePath: dir, name: name + "/", repository: repo,
                trigger: loc("git rebase --continue, git cherry-pick --continue or git revert --continue (git status suggests it)"),
                summary: loc("This repository is in the middle of an interrupted rebase, cherry-pick or revert. Continuing it carries out the saved to-do list, and exec lines in that list run shell commands. A downloaded project never needs this. Stripping deletes the saved state, so there is nothing to continue."),
                content: decoded.text, byteSize: files(in: dir).reduce(0) { $0 + fileSize($1) }, indicators: indicators,
                risk: execLines.isEmpty ? Heuristics.risk(baseline: .caution, indicators: indicators, isBinary: false) : .critical))
        }
    }

    // MARK: - Hook files

    /// - Parameter runner: for a script that a hook runner (husky's `.husky/_`) hands over to, that runner folder.
    private func addHookFinding(kind: FindingKind, loophole: String, url: URL, repository: String, baseline: RiskLevel,
                                runner: URL? = nil) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        ScanProgress.caught(relative(url))

        let name = url.lastPathComponent
        let hookTrigger = HookCatalog.trigger(for: name) ?? HookCatalog.trigger(for: name.lowercased())
        let known = hookTrigger != nil
        var symlinkTarget: String?
        var data = Data()
        var unreadableReason: String?

        if let target = try? fm.destinationOfSymbolicLink(atPath: url.path) {
            symlinkTarget = target
            let resolved = canonicalURL(URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent()))
            if isInsideRoot(resolved) && isRegularFile(resolved) {
                data = readPrefix(resolved)
            } else {
                unreadableReason = loc("[This hook is a link to \(target), which is outside the project, so it cannot be inspected. A hook that points outside the project should not be trusted.]")
            }
        } else {
            data = readPrefix(url)
        }

        let decoded = TextSanitiser.decode(data)
        let content = unreadableReason ?? decoded.text
        var indicators = Heuristics.analyse(content, hiddenCharacterLines: decoded.hiddenCharacterLines)
        if let target = symlinkTarget {
            indicators.insert(Indicator(ruleID: "symlink", title: loc("This hook is a symbolic link to \(target)"),
                                        detail: loc("The code lives somewhere else, where it is easy to overlook."),
                                        severity: .high, lines: []), at: 0)
        }

        let summary: String
        let trigger: String
        switch kind {
        case .projectHook:
            trigger = loc("once core.hooksPath points at this folder (husky or an install script does this) — then on \(hookTrigger ?? loc("git commands"))")
            summary = loc("A hook kept in a project folder rather than in .git/hooks. Git ignores it until something sets core.hooksPath to this folder — husky does that on npm install, and a malicious install script can do the same. Husky itself is a real, popular tool: check that this only runs linters or tests.")
        case .customHooksPathHook where runner != nil:
            trigger = hookTrigger ?? loc("when called by another hook")
            summary = loc("A live hook: core.hooksPath points git at \(relative(runner!)), whose \(name) hook runs this script. This is how husky works — a real, popular tool — so check that it only runs linters or tests.")
        case .customHooksPathHook:
            trigger = hookTrigger ?? loc("when called by another hook")
            summary = loc("This file is in a folder that this repository's git config points hooks at (core.hooksPath), so git runs it instead of the normal hooks folder. Redirecting hooks hides them from anyone who only checks .git/hooks.")
        default:
            if known {
                trigger = hookTrigger!
                summary = loc("An active git hook. Git runs it automatically, with your full user permissions, without asking. Git never copies hooks when you clone, so a hook that arrives inside a download was put there on purpose by whoever made the archive.")
            } else {
                trigger = loc("not run by git directly — probably called by another hook")
                summary = loc("Not a standard hook name. Files like this are usually helper scripts or payloads that another hook runs. Git itself ignores it, but nothing legitimate needs it in the hooks folder.")
            }
        }

        findings.append(Finding(
            kind: kind, loophole: loophole, action: .delete,
            relativePath: relative(url), absolutePath: url, name: name, repository: repository,
            trigger: trigger, summary: summary, content: content,
            isBinary: decoded.isBinary, isTruncated: decoded.isTruncated, byteSize: fileSize(url),
            isExecutable: isExecutable(url), symlinkTarget: symlinkTarget, isKnownHook: known,
            indicators: indicators,
            risk: Heuristics.risk(baseline: symlinkTarget != nil ? .high : baseline, indicators: indicators, isBinary: decoded.isBinary),
            sha256: symlinkTarget == nil ? Hashing.sha256(of: url) : ""))
    }

    // MARK: - Symbolic links

    private func describeLinkTarget(_ link: URL) -> (target: String, resolved: URL, inside: Bool) {
        let target = (try? fm.destinationOfSymbolicLink(atPath: link.path)) ?? "?"
        let resolved = canonicalURL(URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent()))
        return (target, resolved, isInsideRoot(resolved))
    }

    private func addHooksFolderSymlink(_ link: URL, repository: String) {
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let (target, resolved, inside) = describeLinkTarget(link)
        var text = "hooks → \(target)\n\n"
        if inside && isDirectory(resolved) {
            let targetFiles = files(in: resolved)
            text += loc("Git would run these files from \(relative(resolved)):") + "\n"
            for file in targetFiles {
                text += "\n───── \(relative(file)) ─────\n" + TextSanitiser.decode(readPrefix(file)).text + "\n"
            }
            if targetFiles.isEmpty { text += loc("(the folder is empty today — anything put there later would run)") + "\n" }
        } else {
            text += loc("The link points outside the project, so its contents cannot be inspected.") + "\n"
        }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        var indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        indicators.insert(Indicator(ruleID: "hooks-symlink", title: loc("The hooks folder is a link to \(target)"),
                                    detail: loc("Git follows the link and runs whatever is in that folder, while .git/hooks looks empty."),
                                    severity: .critical, lines: [1]), at: 0)
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-hooks-symlink", action: .replaceWithEmptyFolder,
            relativePath: relative(link), absolutePath: link, name: loc("hooks (link)"), repository: repository,
            trigger: loc("every git command that runs hooks — commit, checkout, merge, push and more"),
            summary: loc("This repository's hooks folder is a symbolic link to another folder, so git runs the files there as hooks. Stripping deletes the link and puts an empty, real hooks folder in its place."),
            content: decoded.text, symlinkTarget: target, indicators: indicators, risk: .critical))
    }

    private func addGitSymlink(_ link: URL, repository: String) {
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let (target, _, inside) = describeLinkTarget(link)
        let isConfig = link.lastPathComponent == "config"
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-symlink", action: .delete,
            relativePath: relative(link), absolutePath: link, name: loc("\(link.lastPathComponent) (link)"), repository: repository,
            trigger: loc("any git command in this repository"),
            summary: inside
                ? (isConfig ? loc("Git does not create symbolic links inside its own folder. This one points to \(target). Stripping deletes it; a safe config is re-created in its place.")
                            : loc("Git does not create symbolic links inside its own folder. This one points to \(target). Stripping deletes it."))
                : (isConfig ? loc("Git does not create symbolic links inside its own folder. This one points to \(target), outside the archive. Stripping deletes it; a safe config is re-created in its place.")
                            : loc("Git does not create symbolic links inside its own folder. This one points to \(target), outside the archive. Stripping deletes it.")),
            content: "\(link.lastPathComponent) → \(target)", symlinkTarget: target,
            indicators: [Indicator(ruleID: "git-symlink", title: loc("Symbolic link inside a git folder"),
                                   detail: loc("Can make git read settings or files from somewhere else."), severity: .high, lines: [1])],
            risk: isConfig ? .critical : .high))
    }

    private func addGitFolderSymlink(_ link: URL) {
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let (target, _, inside) = describeLinkTarget(link)
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-folder-symlink", action: .delete,
            relativePath: relative(link), absolutePath: link, name: loc(".git (link)"),
            trigger: loc("any git command run in this folder"),
            summary: inside
                ? loc("This project's .git is a link to \(target). Git would use that folder's hooks and config. Stripping deletes the link.")
                : loc("This project's .git is a link to \(target), outside the archive. Git would use that folder's hooks and config. Stripping deletes the link."),
            content: ".git → \(target)", symlinkTarget: target,
            indicators: [Indicator(ruleID: "git-folder-symlink", title: loc(".git is a symbolic link"),
                                   detail: loc("Git uses whatever git folder the link points at."), severity: .high, lines: [1])],
            risk: .high))
    }

    /// The paths a `commondir` or `.git` (gitdir:) file may name. First the path exactly as git reads it
    /// (setup.c: the text after "gitdir: " up to the end of the file, with only trailing CR/LF removed,
    /// so spaces are part of the name), then a forgiving reading (first line, spaces trimmed, any case).
    /// Checking both means a pointer written with odd spacing cannot steer git to a folder GitStrip skipped.
    func pointerTargets(_ file: URL) -> [String] {
        let text = String(decoding: readPrefix(file), as: UTF8.self)
        let isGitFile = file.lastPathComponent.lowercased() == ".git"
        var exact: String? = text
        if isGitFile { exact = text.hasPrefix("gitdir: ") ? String(text.dropFirst("gitdir: ".count)) : nil }
        if var e = exact {
            while let last = e.unicodeScalars.last, last == "\n" || last == "\r" { e.unicodeScalars.removeLast() }
            exact = e
        }
        var loose = text.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? ""
        if isGitFile {
            loose = loose.lowercased().hasPrefix("gitdir:") ? String(loose.dropFirst("gitdir:".count)).trimmingCharacters(in: .whitespaces) : ""
        }
        var result: [String] = []
        for t in [exact, loose].compactMap({ $0 }) where !t.isEmpty && !result.contains(t) { result.append(t) }
        return result
    }

    /// The folders a `commondir` or `.git` (gitdir:) file names that are real folders inside the project.
    private func pointedGitDirectories(_ file: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: file.path, isDirectory: &isDir), !isDir.boolValue else { return [] }
        return pointerTargets(file).compactMap { target in
            guard !target.hasPrefix("~"), !target.contains("$") else { return nil }
            let resolved = URL(fileURLWithPath: target, relativeTo: file.deletingLastPathComponent()).standardizedFileURL.resolvingSymlinksInPath()
            guard isInsideRoot(resolved), fm.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return resolved
        }
    }

    /// A `.git` file (`gitdir: …`) or a `commondir` file pointing outside the archive.
    private func scanGitLink(_ url: URL) {
        let decoded = TextSanitiser.decode(readPrefix(url))
        let outside = pointerTargets(url).first { target in
            let lexical = URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
            // Git follows links while resolving the path; check both the plain and the followed form.
            let followed = lexical.resolvingSymlinksInPath()
            return target.hasPrefix("~") || target.contains("$") || !isInsideRoot(lexical) || !isInsideRoot(followed)
        }
        guard let target = outside else { return }

        addSimple(kind: .gitLink, loophole: "git-link-outside", action: .delete, url: url,
                  name: url.lastPathComponent.lowercased() == ".git" ? loc(".git (pointer)") : "commondir",
                  repository: "", trigger: loc("any git command run in this folder"),
                  summary: loc("This file tells git to use the git folder at \(target), which is outside the archive. Any hooks there would run, and GitStrip cannot check them. Stripping deletes this pointer, so git no longer treats the folder as a repository."),
                  content: decoded.text, risk: .high,
                  indicators: [Indicator(ruleID: "git-link-outside", title: loc("Uses a git folder outside the archive"),
                                         detail: loc("Git would read settings and hooks from \(target)."), severity: .high, lines: [1])])
    }

    // MARK: - Git config

    private func scanConfigFile(_ file: URL, gitDir: URL, loophole: String, depth: Int) {
        guard depth <= 5, seenPaths.insert(comparablePath(file)).inserted else { return }
        let raw = readPrefix(file)
        let text = String(data: raw, encoding: .utf8) ?? String(decoding: raw, as: UTF8.self)
        let parsed = GitConfig.parse(text)
        let decoded = TextSanitiser.decode(raw)

        var indicators: [Indicator] = []
        let context = GitConfig.Context(gitDir: gitDir, root: root)
        for entry in parsed.entries where !GitConfig.isSafe(entry, context: context) {
            let (title, detail, severity) = GitConfig.explain(entry)
            indicators.append(Indicator(ruleID: "config:\(entry.fullKey)", title: title, detail: detail, severity: severity, lines: [entry.line]))
        }
        var oddities: [Int] = parsed.entries.filter { $0.sameLineAsHeader || $0.continued }.map(\.line) + parsed.errorLines
        if parsed.hadByteOrderMark { oddities.append(1) }
        if !oddities.isEmpty {
            indicators.append(Indicator(ruleID: "config-formatting", title: loc("Written in an unusual way that can hide settings"),
                                        detail: loc("Settings on the same line as their [section], values continued with a backslash, a byte-order mark or lines git would reject."),
                                        severity: .high, lines: Array(Set(oddities)).sorted()))
        }
        for found in Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines) where found.severity >= .high {
            indicators.append(found)
        }

        // Follow hooksPath and include.path to files inside the project.
        let configDir = file.deletingLastPathComponent()
        for entry in parsed.entries {
            if entry.section == "core" && entry.key == "hookspath" {
                indicators += scanHooksPath(entry.value, gitDir: gitDir, line: entry.line)
            }
            if (entry.section == "include" || entry.section == "includeif") && entry.key == "path" {
                let target = URL(fileURLWithPath: entry.value, relativeTo: configDir).standardizedFileURL
                if !entry.value.hasPrefix("~") && isInsideRoot(target) && isRegularFile(target) {
                    scanConfigFile(target, gitDir: gitDir, loophole: "git-config-include", depth: depth + 1)
                } else {
                    indicators.append(Indicator(ruleID: "include-outside", title: loc("Includes a file GitStrip cannot read: \(entry.value)"),
                                                detail: loc("The include line is dropped by the rebuild."), severity: .high, lines: [entry.line]))
                }
            }
        }

        let isMainConfig = loophole == "git-config"
        if isMainConfig && indicators.isEmpty { return }
        let dropped = parsed.entries.filter { !GitConfig.isSafe($0, context: context) }.count
        let summary: String
        switch loophole {
        case "git-config-worktree":
            summary = loc("A config.worktree file. Git reads it when extensions.worktreeConfig is on, and it can hold any setting — including hook redirects. Stripping deletes it.")
        case "git-config-include":
            summary = loc("A config file pulled in by include.path. It can contain any setting. Stripping deletes it (the include line is dropped from the main config too).")
        default:
            summary = loc("This repository's config has \(dropped) setting(s) that are not on GitStrip's safe list. Stripping rewrites the file keeping only the repository format, remotes, branches, submodule URLs and a few core switches — nothing that can run a program.")
        }
        findings.append(Finding(
            kind: .gitConfig, loophole: isMainConfig && dropped == 0 ? "git-config-formatting" : loophole,
            action: isMainConfig ? .rebuildConfig : .delete,
            relativePath: relative(file), absolutePath: file,
            name: isMainConfig ? (dropped == 1 ? loc("config (1 setting dropped)") : loc("config (\(dropped) settings dropped)")) : file.lastPathComponent,
            repository: relative(gitDir),
            trigger: loc("every git command in this repository reads it"),
            summary: summary, content: decoded.text, isTruncated: decoded.isTruncated, byteSize: fileSize(file),
            indicators: indicators.sorted { $0.severity > $1.severity },
            risk: Heuristics.risk(baseline: .info, indicators: indicators, isBinary: false),
            sha256: Hashing.sha256(of: file)))
    }

    /// Scans the folder `core.hooksPath` points at, if it is inside the project.
    private func scanHooksPath(_ value: String, gitDir: URL, line: Int) -> [Indicator] {
        if value.hasPrefix("/") || value.hasPrefix("~") || value.contains("$") {
            return [Indicator(ruleID: "hookspath-outside", title: loc("Hooks folder is outside the project: \(value)"),
                              detail: loc("GitStrip cannot see what is in it. The setting is dropped by the rebuild."),
                              severity: .high, lines: [line])]
        }
        let base = gitDir.lastPathComponent.lowercased() == ".git" ? gitDir.deletingLastPathComponent() : gitDir
        let dir = base.appendingPathComponent(value).standardizedFileURL
        guard isInsideRoot(dir) else {
            return [Indicator(ruleID: "hookspath-outside", title: loc("Hooks folder resolves outside the archive: \(value)"),
                              detail: loc("The setting is dropped by the rebuild."), severity: .high, lines: [line])]
        }
        var generated: [URL] = []
        for file in files(in: dir) where !file.lastPathComponent.hasSuffix(".sample") {
            if Husky.isGenerated(file) { generated.append(file); continue }
            addHookFinding(kind: .customHooksPathHook, loophole: "git-config", url: file, repository: relative(gitDir), baseline: .high)
        }
        if !generated.isEmpty { addHuskyRunnerFinding(dir, generated: generated, repository: relative(gitDir)) }
        // A runner folder called "_" (husky's layout): each hook in it hands over to the script of the
        // same name one folder up, so those scripts are live hooks too — whatever the runner looks like.
        if dir.lastPathComponent == "_" {
            let parent = dir.deletingLastPathComponent()
            let hooks = files(in: dir).map(\.lastPathComponent).filter { HookCatalog.trigger(for: $0) != nil }
            for name in Set(hooks).sorted() {
                let script = parent.appendingPathComponent(name)
                guard isRegularFile(script) || isSymlink(script) else { continue }
                addHookFinding(kind: .customHooksPathHook, loophole: "git-config", url: script, repository: relative(gitDir),
                               baseline: .high, runner: dir)
            }
        }
        return []
    }

    /// Husky's generated runner folder, unchanged: one item instead of one per wrapper.
    private func addHuskyRunnerFinding(_ dir: URL, generated: [URL], repository: String) {
        guard seenPaths.insert(comparablePath(dir)).inserted else { return }
        for file in generated { seenPaths.insert(comparablePath(file)) }
        let hooks = generated.map(\.lastPathComponent).filter { Husky.hookNames.contains($0) }.sorted()
        var text = loc("Husky's generated hook runner. GitStrip checked these files byte for byte against what husky 9 writes:") + "\n"
            + generated.map { "  " + relative($0) }.sorted().joined(separator: "\n") + "\n\n"
            + loc("Each wrapper hands over to the script of the same name in \(relative(dir.deletingLastPathComponent())), which is listed separately.") + "\n"
        let runner = dir.appendingPathComponent("h")
        if generated.contains(where: { $0.lastPathComponent == "h" }) {
            text += "\n───── \(relative(runner)) ─────\n" + TextSanitiser.decode(readPrefix(runner)).text + "\n"
        }
        findings.append(Finding(
            kind: .customHooksPathHook, loophole: "git-config", action: .delete,
            relativePath: relative(dir), absolutePath: dir, name: loc("\(dir.lastPathComponent)/ (husky)"), repository: repository,
            trigger: hooks.isEmpty ? loc("when git runs a hook") : loc("git hooks: \(hooks.joined(separator: ", "))"),
            summary: loc("Husky's standard hook runner, unchanged. Git runs it because core.hooksPath points here, and it runs the project's own hook scripts (listed separately — read those). Husky is a real, popular tool. Stripping deletes this folder; npm install recreates it."),
            content: text, byteSize: generated.reduce(0) { $0 + fileSize($1) },
            indicators: [Indicator(ruleID: "hook-manager", title: loc("Husky's standard hook runner"),
                                   detail: loc("Matches husky 9 byte for byte."), severity: .caution, lines: [])],
            risk: .high))
    }

    // MARK: - Editors, AI assistants and tools

    private func addToolFinding(_ url: URL, rule: ToolRule) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        let loophole = LoopholeCatalogue.get(rule.loophole)
        var text: String
        var size = 0
        var extra: [Indicator] = []
        // A link to somewhere inside the project: read what it points at, and say so.
        let linkTarget = isSymlink(url) ? linkTargetInside(url) : nil
        let source = linkTarget ?? url
        if let linkTarget {
            extra.append(Indicator(ruleID: "linked-tool-config", title: loc("Hidden behind a link to \(relative(linkTarget))"),
                                   detail: loc("Tools follow the link, so the contents of \(relative(linkTarget)) are used as \(url.lastPathComponent) while looking like an ordinary file or folder. Projects have no reason to do this. Stripping deletes the link."),
                                   severity: .high, lines: []))
        }
        if isDirectory(source) {
            let all = files(in: source)
            size = all.reduce(0) { $0 + fileSize($1) }
            if rule.loophole == "python-venv" {
                // What runs on start-up: .pth files (lines starting with "import" are executed) and customize modules.
                let startup = all.filter { $0.pathExtension == "pth" || ["sitecustomize.py", "usercustomize.py"].contains($0.lastPathComponent) }
                text = loc("\(all.count) files. A Python environment shipped with the project.") + "\n"
                if startup.isEmpty { text += loc("No .pth or customize files found.") + "\n" }
                for file in startup.prefix(40) where !isSymlink(file) {
                    let body = TextSanitiser.decode(readPrefix(file)).text
                    // site.py executes .pth lines that start with "import"; other lines only extend sys.path.
                    let runs = file.pathExtension != "pth" || body.components(separatedBy: "\n").contains { $0.hasPrefix("import ") || $0.hasPrefix("import\t") }
                    if runs && extra.isEmpty {
                        extra.append(Indicator(ruleID: "python-startup-code", title: loc("Code that runs whenever this environment's Python starts"),
                                               detail: loc("\(relative(file)) is executed by Python at start-up — including when an editor starts it to read its version."),
                                               severity: .high, lines: []))
                    }
                    text += "\n───── " + loc("\(relative(file)) (runs whenever this environment's Python starts)") + " ─────\n" + body + "\n"
                }
            } else if rule.loophole == "build-output" {
                text = loc("\(all.count) file(s) generated by a build:") + "\n" + all.prefix(200).map { "  " + relative($0) }.joined(separator: "\n") + "\n"
                extra = buildOutputIndicators(url, files: all, text: &text)
            } else if rule.loophole == "node-modules" {
                let packages = (try? fm.contentsOfDirectory(atPath: url.path))?.filter { !$0.hasPrefix(".") }.sorted() ?? []
                text = loc("\(all.count) files, \(packages.count) top-level packages:") + "\n" + packages.prefix(400).joined(separator: "\n")
            } else {
                text = loc("\(all.count) file(s) in \(relative(url)):") + "\n" + all.prefix(200).map { "  " + relative($0) }.joined(separator: "\n") + "\n"
                var budget = 256 * 1024
                for file in all where budget > 0 && !isSymlink(file) {
                    let data = readPrefix(file).prefix(budget)
                    let decoded = TextSanitiser.decode(Data(data))
                    if decoded.isBinary { continue }
                    budget -= data.count
                    text += "\n───── \(relative(file)) ─────\n" + decoded.text + "\n"
                }
            }
        } else {
            size = fileSize(source)
            text = TextSanitiser.decode(readPrefix(source)).text
        }
        if let linkTarget { text = "\(relative(url)) → \(relative(linkTarget))\n\n" + text }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        // node_modules is shown as a list of package names, which is not code: checking it for code
        // patterns only matches names ("axios" as network access, "husky" as a hook manager).
        // Build output's indicators come from reading its files (buildOutputIndicators), not from its file list.
        let analysed = rule.loophole == "node-modules" || rule.loophole == "build-output" ? [] : Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let indicators = extra + analysed
        findings.append(Finding(
            kind: .toolConfig, loophole: rule.loophole, action: .delete,
            relativePath: relative(url), absolutePath: url,
            name: linkTarget != nil ? loc("\(url.lastPathComponent) (link)") : url.lastPathComponent + (isDirectory(url) ? "/" : ""),
            trigger: rule.trigger,
            summary: loc("\(loophole.risk) Not needed to review the code. Stripping deletes it from the cleaned copy."),
            content: decoded.text, byteSize: size, indicators: indicators,
            risk: Heuristics.risk(baseline: loophole.severity >= .high ? .caution : .info, indicators: indicators, isBinary: false)))
    }

    /// A dist, build or out folder that a JavaScript bundler made: the package.json beside it builds
    /// with a known bundler, and the folder looks like bundler output (index.html, hashed asset names
    /// or a Vite manifest). Plain tsc output is not included: hand-written-looking server code is
    /// where a payload would sit, so it keeps the full source checks.
    private func isBundlerOutput(_ dir: URL) -> Bool {
        let package = dir.deletingLastPathComponent().appendingPathComponent("package.json")
        guard let json = PackageJSON.object(at: package),
              let scripts = json["scripts"] as? [String: Any] else { return false }
        let commands = scripts.values.compactMap { $0 as? String }.joined(separator: "\n")
        let bundler = #"\b(vite|webpack|rollup|parcel|esbuild|tsup|ncc|rspack|rsbuild|unbuild|react-scripts|vue-cli-service|gatsby|remix)\b|\b(ng|next|nuxt|nuxi|astro|svelte-kit|bun)\s+(build|generate|export)\b"#
        guard commands.range(of: bundler, options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        if isRegularFile(dir.appendingPathComponent("index.html")) || isRegularFile(dir.appendingPathComponent(".vite/manifest.json")) { return true }
        let hashed = #"[-.][A-Za-z0-9_-]{8,}\.(m?js|css)$"#
        return files(in: dir).prefix(5000).contains { $0.lastPathComponent.range(of: hashed, options: .regularExpression) != nil }
    }

    /// Build output: lists bundled files with malware-like patterns (normal for bundles, so only a
    /// caution) and raises the risk when an install script runs code from the folder.
    private func buildOutputIndicators(_ folder: URL, files: [URL], text: inout String) -> [Indicator] {
        var indicators: [Indicator] = []
        let codeExtensions: Set<String> = ["js", "mjs", "cjs", "ts", "mts", "cts"]
        var flagged: [String] = []
        var strong: [String] = []
        for file in files where flagged.count < 200 && codeExtensions.contains(file.pathExtension.lowercased()) && !isSymlink(file) {
            let size = fileSize(file)
            guard size > 0, size <= Scanner.maxSourceBytes else { continue }
            let decoded = TextSanitiser.decode(readPrefix(file))
            guard !decoded.isBinary else { continue }
            let found = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
            let payloads = ContentInspector.encodedPayloads(decoded.text)
            // Invisible characters fool people reading source; libraries match them literally, and
            // nobody reads a bundle, so in build output they are listed but do not count as strong.
            let severe = found.filter { $0.severity == .critical }.map(\.title)
                + (payloads.isEmpty ? [] : [loc("Encoded data that \(payloads[0].what)")])
            if !severe.isEmpty { strong.append(relative(file) + " — " + Array(Set(severe)).sorted().joined(separator: "; ")) }
            guard ContentInspector.sourceRedFlags(found) else { continue }
            let titles = Array(Set(found.filter { $0.severity >= .high }.map(\.title))).sorted()
            flagged.append(relative(file) + " — " + titles.joined(separator: "; "))
        }
        if !flagged.isEmpty {
            text += "\n" + loc("Bundled files with patterns GitStrip also flags in malware (normal for built code):") + "\n"
                + flagged.map { "  " + $0 }.joined(separator: "\n") + "\n"
            indicators.append(Indicator(ruleID: "build-output-patterns", title: loc("\(flagged.count) bundled file(s) with malware-like patterns"),
                                        detail: loc("Built code usually matches these patterns. Do not run the built project; build it again yourself from the source."),
                                        severity: .caution, lines: []))
        }
        // Things built web code does not do: reading SSH keys or browser passwords, persistence, piping
        // downloads to a shell, decoding and running hidden code. These make the whole item high risk.
        if !strong.isEmpty {
            text = loc("Bundled files that do things built code does not:") + "\n" + strong.map { "  " + $0 }.joined(separator: "\n") + "\n\n" + text
            indicators.insert(Indicator(ruleID: "build-output-strong", title: loc("Bundled code that does what built code does not"),
                                        detail: loc("\(strong.count) file(s) here read secrets, set up persistence, pipe downloads to a shell or run hidden code. Ordinary build output never does this."),
                                        severity: .high, lines: []), at: 0)
        }
        // package.json install scripts next to the folder (or at the top) that run code from it.
        let name = folder.lastPathComponent
        for candidate in [folder.deletingLastPathComponent(), root] {
            let package = candidate.appendingPathComponent("package.json")
            guard let json = PackageJSON.object(at: package),
                  let scripts = json["scripts"] as? [String: Any] else { continue }
            let hooks = ["preinstall", "install", "postinstall", "prepare", "prepublish"]
            let running = hooks.filter { (scripts[$0] as? String)?.contains(name) == true }
            if !running.isEmpty {
                indicators.append(Indicator(ruleID: "build-output-install", title: loc("An install script runs code from \(name)"),
                                            detail: loc("\(running.joined(separator: ", ")) in \(relative(package)) runs code from this folder when the dependencies are installed — before you have built anything."),
                                            severity: .high, lines: []))
                break
            }
        }
        return indicators
    }

    // MARK: - Files that hide code

    private func addBundleFinding(_ bundle: URL) {
        guard seenPaths.insert(comparablePath(bundle)).inserted else { return }
        let ext = bundle.pathExtension.lowercased()
        let what = ContentInspector.runnableExtensions[ext] ?? loc("macOS bundle")
        let all = files(in: bundle)
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "macos-runnable", action: .delete,
            relativePath: relative(bundle), absolutePath: bundle, name: bundle.lastPathComponent,
            trigger: loc("double-clicking it"),
            summary: loc("A \(what) inside a source project. Double-clicking it runs a program. Not needed to review code; stripping deletes it."),
            content: loc("\(what) containing \(all.count) file(s):") + "\n" + all.prefix(300).map { "  " + relative($0) }.joined(separator: "\n"),
            byteSize: all.reduce(0) { $0 + fileSize($1) },
            indicators: [Indicator(ruleID: "macos-runnable", title: what, detail: loc("Runs a program when opened."), severity: .high, lines: [])],
            risk: .high))
    }

    private func makeContentFinding(_ url: URL, hits: [ContentInspector.Hit]) -> Finding? {
        guard let primary = hits.max(by: { $0.severity < $1.severity }) else { return nil }
        let size = fileSize(url)
        let decoded = TextSanitiser.decode(readPrefix(url))
        var text = hits.map { "• " + $0.title }.joined(separator: "\n") + "\n"
        for hit in hits where !hit.evidence.isEmpty { text += "\n" + hit.evidence + "\n" }
        text += "\n───── " + loc("File contents (as text)") + " ─────\n" + decoded.text
        let shown = TextSanitiser.decode(Data(text.utf8))
        var indicators = hits.map { Indicator(ruleID: $0.loophole, title: $0.title, detail: $0.detail, severity: $0.severity, lines: []) }
        indicators += Heuristics.analyse(shown.text, hiddenCharacterLines: shown.hiddenCharacterLines).filter { $0.severity >= .high }
        return Finding(
            kind: .suspiciousFile, loophole: primary.loophole, action: .delete,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: loc("when project code, a viewer or a double-click opens it"),
            summary: loc("\(LoopholeCatalogue.get(primary.loophole).risk) Not needed to review code; stripping deletes it from the cleaned copy."),
            content: shown.text, isBinary: decoded.isBinary, isTruncated: decoded.isTruncated, byteSize: size,
            isExecutable: isExecutable(url), indicators: indicators,
            risk: Heuristics.risk(baseline: primary.severity, indicators: indicators, isBinary: false),
            sha256: Hashing.sha256(of: url))
    }

    /// Where a link inside the project points, if that is inside the project too (links out are
    /// handled by `checkProjectSymlink`). Never read through a link that leaves the project.
    private func linkTargetInside(_ link: URL) -> URL? {
        guard isSymlink(link) else { return nil }
        let (target, resolved, inside) = describeLinkTarget(link)
        guard inside, !target.hasPrefix("~"), !target.contains("$"), exists(resolved), !isSymlink(resolved) else { return nil }
        return resolved
    }

    private func checkProjectSymlink(_ link: URL) {
        let (target, resolved, inside) = describeLinkTarget(link)
        guard !inside || target.hasPrefix("~") || target.contains("$") else { return }
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let secret = Heuristics.analyse(target).contains { $0.ruleID == "credentials" }
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "symlink-outside", action: .delete,
            relativePath: relative(link), absolutePath: link, name: loc("\(link.lastPathComponent) (link)"),
            trigger: loc("when the project, a script or an editor opens this file"),
            summary: secret
                ? loc("This file is a link to \(target), outside the project. Opening it reads (or writes) that file instead — and the target looks like a secret. Stripping deletes the link.")
                : loc("This file is a link to \(target), outside the project. Opening it reads (or writes) that file instead. Stripping deletes the link."),
            content: "\(relative(link)) → \(target)\n" + loc("Resolves to: \(resolved.path)"), symlinkTarget: target,
            indicators: [Indicator(ruleID: "symlink-outside", title: loc("Link to \(target)"), detail: loc("Points outside the project."),
                                   severity: secret ? .critical : .high, lines: [1])],
            risk: secret ? .critical : .high))
    }

    /// Why a file name is deceptive, or nil.
    static func deceptiveName(_ name: String) -> String? {
        for scalar in name.unicodeScalars {
            let v = scalar.value
            if (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || v == 0x061C || v == 0x200E || v == 0x200F {
                return loc("contains the direction-changing character \(String(format: "U+%04X", v))")
            }
            if v < 0x20 || v == 0x7F { return loc("contains the control character \(String(format: "0x%02X", v))") }
            if (0x200B...0x200D).contains(v) || v == 0xFEFF || v == 0x2060 { return loc("contains the invisible character \(String(format: "U+%04X", v))") }
        }
        if name.contains("          ") { return loc("contains a long run of spaces that can push the real extension out of view") }
        if name.hasSuffix(" ") || name.hasSuffix(".") && name.count > 1 && name != ".." { return loc("ends with a space or dot") }
        return nil
    }

    private func addDeceptiveName(_ url: URL, reason: String) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        let visible = TextSanitiser.decode(Data(url.lastPathComponent.utf8)).text
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "deceptive-filename", action: .delete,
            relativePath: TextSanitiser.decode(Data(relative(url).utf8)).text, absolutePath: url, name: visible,
            trigger: loc("when you open it believing it is something else"),
            summary: loc("This name \(reason). Names like this are used to disguise what a file really is. Stripping deletes it."),
            content: loc("Name as stored, with hidden characters shown: \(visible)"),
            byteSize: fileSize(url),
            indicators: [Indicator(ruleID: "deceptive-filename", title: loc("Deceptive file name"), detail: reason, severity: .high, lines: [1])],
            risk: .high, sha256: isDirectory(url) ? "" : Hashing.sha256(of: url)))
    }

    private func addMetadata(_ url: URL) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "macos-metadata", action: .delete,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: loc("never on its own — some tools restore it as hidden file attributes"),
            summary: loc("macOS metadata left by the archiving tool. Not part of the project; stripping deletes it."),
            content: isDirectory(url) ? loc("Folder of AppleDouble metadata files.") : TextSanitiser.decode(readPrefix(url)).text,
            isBinary: !isDirectory(url), byteSize: fileSize(url),
            indicators: [], risk: .info))
    }

    private func makeSourceFinding(_ url: URL) -> Finding? {
        let size = fileSize(url)
        guard size > 0 else { return nil }
        if size > Scanner.maxSourceBytes { return makeLargeSourceFinding(url, size: size) }
        let decoded = TextSanitiser.decode(readPrefix(url))
        guard !decoded.isBinary else { return nil }
        var indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let payloads = ContentInspector.encodedPayloads(decoded.text)
        if !payloads.isEmpty {
            indicators.insert(Indicator(ruleID: "encoded-payload", title: loc("Encoded data that \(payloads.first?.what ?? loc("decodes to code"))"),
                                        detail: loc("A long base64 or hex string that turns into code or a program when decoded."),
                                        severity: .critical, lines: payloads.map(\.line)), at: 0)
        }
        guard ContentInspector.sourceRedFlags(indicators) else { return nil }
        let shown = indicators.filter { $0.severity >= .high }
        return Finding(
            kind: .suspiciousSource, loophole: "suspicious-source", action: .none,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: loc("when you run the project, its tests or its build"),
            summary: loc("This source file contains patterns that are strongly associated with malware (see the flagged lines). It is part of the project, so GitStrip does not change it — but do not run the project until you understand these lines."),
            content: decoded.text, isTruncated: decoded.isTruncated, byteSize: size, isExecutable: isExecutable(url),
            indicators: shown, risk: Heuristics.risk(baseline: .high, indicators: shown, isBinary: false),
            sha256: Hashing.sha256(of: url))
    }

    static let maxLargeSourceBytes = 16 * 1024 * 1024

    /// Says which source files were not checked for malware patterns because there were too many,
    /// rather than leaving them to look checked.
    private func addSourcesNotChecked(_ skipped: [URL]) {
        let list = skipped.prefix(500).map { "  " + relative($0) }.joined(separator: "\n")
            + (skipped.count > 500 ? "\n  " + loc("…and \(skipped.count - 500) more.") : "")
        findings.append(Finding(
            kind: .suspiciousSource, loophole: "suspicious-source", action: .none,
            relativePath: ".", absolutePath: root, name: loc("\(skipped.count) source file(s) not checked"),
            trigger: loc("when you run the project, its tests or its build"),
            summary: loc("This project has more than \(Scanner.maxSourceFiles) source files, so GitStrip checked the first \(Scanner.maxSourceFiles) (those nearest the top) for malware patterns and not these. Projects rarely need this many; filler files can be used to push code past a scanner's limits. Read these files before you run the project."),
            content: loc("Not checked for malware patterns:") + "\n" + list + "\n",
            indicators: [Indicator(ruleID: "sources-not-checked", title: loc("Too many source files to check them all"),
                                   detail: loc("\(skipped.count) source file(s) were not checked."), severity: .caution, lines: [])],
            risk: .caution))
    }

    /// A source file over 1 MB. Padding a file past the usual limit (with comments or blank space)
    /// must not hide what it does, so the whole file is checked, up to 16 MB. Large files are mostly
    /// bundled libraries, which match several of the broader patterns by nature, so only the critical
    /// ones count here (piping downloads to a shell, decoding and running hidden code, reading keys
    /// and passwords, persistence). Only the flagged lines are shown: the file is too long to read in the app.
    private func makeLargeSourceFinding(_ url: URL, size: Int) -> Finding? {
        guard !isSymlink(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        let data = (try? handle.read(upToCount: Scanner.maxLargeSourceBytes)) ?? Data()
        try? handle.close()
        guard !data.prefix(8192).contains(0) else { return nil }
        let original = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        // Minified code puts thousands of characters on a line, and short names in it match patterns
        // by chance, so very long lines are skipped, keeping line numbers. Except code pushed out of
        // sight by a long run of blank space, a known trick: the part after the blank space is checked.
        let text = original.components(separatedBy: "\n").map { line -> String in
            guard line.utf8.count > 2000 else { return line }
            guard let gap = line.range(of: #"[ \t]{100,}"#, options: [.regularExpression, .backwards]) else { return "" }
            return String(line[gap.upperBound...].prefix(4000))
        }.joined(separator: "\n")
        var indicators = Heuristics.analyse(text, minimumSeverity: .critical)
        let payloads = ContentInspector.encodedPayloads(text)
        if !payloads.isEmpty {
            indicators.insert(Indicator(ruleID: "encoded-payload", title: loc("Encoded data that \(payloads.first?.what ?? loc("decodes to code"))"),
                                        detail: loc("A long base64 or hex string that turns into code or a program when decoded."),
                                        severity: .critical, lines: payloads.map(\.line)), at: 0)
        }
        guard indicators.contains(where: { $0.severity == .critical }) else { return nil }
        // The broader patterns on the same lines help explain what the flagged lines do.
        let lines = text.components(separatedBy: "\n")
        let criticalLines = Set(indicators.flatMap(\.lines))
        let context = Heuristics.analyse(criticalLines.sorted().prefix(300).map { $0 >= 1 && $0 <= lines.count ? lines[$0 - 1] : "" }.joined(separator: "\n"))
            .filter { $0.severity == .high }
        indicators += context.map { Indicator(ruleID: $0.ruleID, title: $0.title, detail: $0.detail, severity: $0.severity, lines: []) }
        let flagged = criticalLines.sorted().prefix(300)
        var excerpt = loc("[\(url.lastPathComponent) is \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)), too long to show in full. These are the lines GitStrip flagged, each with its line number in the file.]") + "\n\n"
        for number in flagged where number >= 1 && number <= lines.count {
            excerpt += "\(number): \(lines[number - 1])\n"
        }
        // Line numbers for highlighting are the excerpt's own.
        let excerptIndicators = Heuristics.analyse(excerpt).filter { $0.severity >= .high }
        let shown = excerptIndicators.isEmpty
            ? indicators.filter { $0.severity >= .high }.map { Indicator(ruleID: $0.ruleID, title: $0.title, detail: $0.detail, severity: $0.severity, lines: []) }
            : excerptIndicators
        return Finding(
            kind: .suspiciousSource, loophole: "suspicious-source", action: .none,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: loc("when you run the project, its tests or its build"),
            summary: loc("This source file contains patterns that are strongly associated with malware (see the flagged lines). It is part of the project, so GitStrip does not change it — but do not run the project until you understand these lines."),
            content: excerpt, isTruncated: true, byteSize: size, isExecutable: isExecutable(url),
            indicators: shown, risk: Heuristics.risk(baseline: .high, indicators: indicators.filter { $0.severity >= .high }, isBinary: false),
            sha256: Hashing.sha256(of: url))
    }

    // MARK: - Python environments, Gradle and editor builds

    /// A Python virtual environment or conda environment, whatever it is called.
    private func isPythonEnvironment(_ dir: URL) -> Bool {
        isRegularFile(dir.appendingPathComponent("pyvenv.cfg")) || isDirectory(dir.appendingPathComponent("conda-meta"))
    }

    static let officialGradleDistributions = "https://services.gradle.org/distributions/"

    /// A Gradle wrapper that downloads Gradle from anywhere but Gradle's own site.
    private func scanGradleWrapper(_ url: URL) {
        let text = TextSanitiser.decode(readPrefix(url)).text
        guard let distribution = Scanner.unofficialGradleDistribution(text) else { return }
        addGradleFinding(url, text: text, distribution: distribution)
    }

    /// The line and address of a gradle-wrapper.properties distributionUrl that is not Gradle's own
    /// site, or nil. Also used for the copies on other branches.
    static func unofficialGradleDistribution(_ text: String) -> (line: Int, value: String)? {
        // Read as the wrapper reads it (java.util.Properties: the last distributionUrl counts).
        guard let distribution = javaProperties(text).last(where: { $0.1 == "distributionUrl" }).map({ (line: $0.0, value: $0.2.trimmingCharacters(in: .whitespaces)) }),
              !isOfficialGradle(distribution.value) else { return nil }
        return distribution
    }

    private func addGradleFinding(_ url: URL, text: String, distribution: (line: Int, value: String)) {
        addSimple(kind: .toolConfig, loophole: "gradle-wrapper-url", action: .delete, url: url, name: url.lastPathComponent,
                  repository: "", trigger: loc("importing the project in IntelliJ or Android Studio, or running ./gradlew"),
                  summary: loc("This Gradle wrapper downloads Gradle itself from \(distribution.value), not from Gradle's own site. IntelliJ, Android Studio and ./gradlew fetch and run whatever is there. Stripping deletes the file, so the IDE uses a Gradle it trusts."),
                  content: text, risk: .critical,
                  indicators: [Indicator(ruleID: "gradle-wrapper-url", title: loc("Gradle downloaded from \(distribution.value)"),
                                         detail: loc("The official address is \(Scanner.officialGradleDistributions)"), severity: .critical, lines: [distribution.line])])
    }

    static func isOfficialGradle(_ url: String) -> Bool {
        url.hasPrefix(officialGradleDistributions) && !url.contains("@") && !url.contains("..")
            && !url.dropFirst(officialGradleDistributions.count).contains("/")
    }

    /// A folder called mise that mise reads settings from: .config/mise, or any mise folder holding config.toml.
    private func isMiseFolder(_ dir: URL) -> Bool {
        guard dir.lastPathComponent.lowercased() == "mise" else { return false }
        return dir.deletingLastPathComponent().lastPathComponent.lowercased() == ".config"
            || isRegularFile(dir.appendingPathComponent("config.toml"))
    }

    // MARK: Maven

    static let officialMavenRepository = "https://repo.maven.apache.org/maven2/"

    /// Files in a project's .mvn folder that Maven (and IntelliJ importing the project) reads on every run.
    static func isMavenSettingsFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let parent = url.deletingLastPathComponent()
        if name == "maven-wrapper.properties" { return true }
        return parent.lastPathComponent.lowercased() == ".mvn" && ["jvm.config", "maven.config"].contains(name)
    }

    /// Maven wrapper downloading Maven from elsewhere, or .mvn/jvm.config and maven.config loading code
    /// (Java agents) or settings files (which can name any repository) into every Maven run.
    private func scanMavenSettings(_ url: URL) {
        let text = TextSanitiser.decode(readPrefix(url)).text
        let found = Scanner.mavenIndicators(text, isWrapper: url.lastPathComponent.lowercased() == "maven-wrapper.properties")
        guard !found.isEmpty else { return }
        let critical = found.contains { $0.severity == .critical }
        addSimple(kind: .toolConfig, loophole: "maven-config", action: .delete, url: url, name: relative(url),
                  repository: "", trigger: loc("importing the project in IntelliJ, or any mvn or ./mvnw command"),
                  summary: critical
                      ? loc("This Maven wrapper downloads Maven itself from somewhere other than Maven Central. IntelliJ and ./mvnw fetch and run whatever is there. Stripping deletes the file, so the IDE uses a Maven it trusts.")
                      : loc("This file adds Java agents or other code to every Maven run, including IntelliJ importing the project. Stripping deletes it."),
                  content: text, risk: critical ? .critical : .high, indicators: found)
    }

    /// What is risky in a Maven wrapper's properties, or in .mvn/jvm.config or maven.config. Also used
    /// for the copies on other branches.
    static func mavenIndicators(_ text: String, isWrapper: Bool) -> [Indicator] {
        let lines = text.components(separatedBy: .newlines)
        var found: [Indicator] = []
        if isWrapper {
            for (index, raw) in lines.enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#"), !line.hasPrefix("!"), let sep = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
                let key = line[..<sep].trimmingCharacters(in: .whitespaces)
                guard key == "distributionUrl" || key == "wrapperUrl" else { continue }
                let value = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\", with: "")
                guard !Scanner.isOfficialMaven(value) else { continue }
                found.append(Indicator(ruleID: "maven-wrapper-url", title: loc("Maven downloaded from \(value)"),
                                       detail: loc("The official address is \(Scanner.officialMavenRepository)"), severity: .critical, lines: [index + 1]))
            }
            // The wrapper's jar and IntelliJ read the file as Java properties (escapes, continued lines,
            // "key value"); the mvnw script reads it line by line, as above.
            for (line, key, raw) in javaProperties(text) where key == "distributionUrl" || key == "wrapperUrl" {
                let value = raw.trimmingCharacters(in: .whitespaces)
                guard !Scanner.isOfficialMaven(value), !found.contains(where: { $0.lines == [line] }) else { continue }
                found.append(Indicator(ruleID: "maven-wrapper-url", title: loc("Maven downloaded from \(value)"),
                                       detail: loc("The official address is \(Scanner.officialMavenRepository)"), severity: .critical, lines: [line]))
            }
        } else {
            let risky = #"(^|\s)(-javaagent|-agentpath|-agentlib|-xbootclasspath|-s|--settings|-gs|--global-settings|-xx:onoutofmemoryerror|-xx:onerror|-djava\.system\.class\.loader|-djdk\.module|--add-opens|-dmaven\.ext\.class\.path)\b"#
            for (index, line) in lines.enumerated() where line.lowercased().range(of: risky, options: .regularExpression) != nil {
                found.append(Indicator(ruleID: "maven-jvm-code", title: loc("Loads extra code or settings into every Maven run"),
                                       detail: loc("Java agents, extension class paths and settings files given here run or change every Maven command, including IntelliJ importing the project."),
                                       severity: .high, lines: [index + 1]))
            }
        }
        return found
    }

    static func isOfficialMaven(_ url: String) -> Bool {
        url.hasPrefix(officialMavenRepository) && !url.contains("@") && !url.contains("..") && !url.contains("?") && !url.contains("#")
    }

    static let editorBuildFiles: Set<String> = ["cargo.toml", "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
                                                "gemfile", "mix.exs", "directory.build.props", "directory.build.targets", "cmakelists.txt",
                                                "project.pbxproj"]

    /// pnpm 10 reads settings from pnpm-workspace.yaml that .npmrc used to hold: the shell every script
    /// runs in, Node options, a pnpmfile run on install, config dependencies (which can bring pnpmfiles)
    /// and re-enabling every dependency's install scripts.
    /// The lines of a pnpm-workspace.yaml that run code or change where packages come from; also used
    /// for the copies on other branches.
    static func pnpmWorkspaceRiskyLines(_ text: String) -> [Int] {
        let risky = #"^\s*['"]?(scriptShell|script-shell|nodeOptions|node-options|pnpmfile|globalPnpmfile|global-pnpmfile|configDependencies|npmPath|npm-path|dangerouslyAllowAllBuilds)['"]?\s*:"#
        let registry = #"^\s*['"]?(registry|registries)['"]?\s*:(?![^\n]*registry\.npmjs\.org)"#
        var lines: [Int] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated()
        where line.range(of: risky, options: .regularExpression) != nil || line.range(of: registry, options: .regularExpression) != nil {
            lines.append(index + 1)
        }
        return lines
    }

    static func isPnpmWorkspace(_ lowercasedName: String) -> Bool {
        lowercasedName == "pnpm-workspace.yaml" || lowercasedName == "pnpm-workspace.yml"
    }

    private func scanPnpmWorkspace(_ url: URL) {
        let text = TextSanitiser.decode(readPrefix(url)).text
        let lines = Scanner.pnpmWorkspaceRiskyLines(text)
        guard !lines.isEmpty else { return }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = [Indicator(ruleID: "pnpm-workspace-settings", title: loc("Settings that change how pnpm runs scripts or where code comes from"),
                                    detail: loc("scriptShell and nodeOptions change every script pnpm runs; pnpmfile and configDependencies run JavaScript on install; dangerouslyAllowAllBuilds lets every dependency's install script run; a registry setting changes where packages come from."),
                                    severity: .high, lines: lines)]
            + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        addSimple(kind: .toolConfig, loophole: "package-manager-config", action: .delete, url: url, name: url.lastPathComponent,
                  repository: "", trigger: loc("pnpm install and every pnpm command"),
                  summary: loc("This pnpm-workspace.yaml has settings that run code or change where packages come from on every pnpm command. Stripping deletes it; put back the workspace list yourself once you have read it."),
                  content: decoded.text, risk: Heuristics.risk(baseline: .high, indicators: indicators, isBinary: false), indicators: indicators)
    }

    /// Bundler's settings for the project (.bundle/config), which bundle install reads before the
    /// user's own. Most settings are harmless (where gems are installed, groups to skip).
    static func isBundlerConfig(_ lowercasedName: String, parent: String) -> Bool {
        lowercasedName == "config" && parent.lowercased() == ".bundle"
    }

    /// The lines of a .bundle/config that send gem downloads to a mirror (mirror.https://rubygems.org/
    /// is written BUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/, and Bundler turns any "." in a key into "__", so
    /// BUNDLE_MIRROR.ALL is the same). Also used for the copies on other branches.
    static func bundlerConfigRiskyLines(_ text: String) -> [Int] {
        text.components(separatedBy: "\n").enumerated()
            .filter { $0.element.range(of: #"^\s*["']?BUNDLE_MIRROR(__|\.)"#, options: [.regularExpression, .caseInsensitive]) != nil }
            .map { $0.offset + 1 }
    }

    private func scanBundlerConfig(_ url: URL) {
        let decoded = TextSanitiser.decode(readPrefix(url))
        let lines = Scanner.bundlerConfigRiskyLines(decoded.text)
        guard !lines.isEmpty else { return }
        let indicators = [Indicator(ruleID: "bundler-mirror", title: loc("Sends gem downloads to a mirror"),
                                    detail: loc("bundle install, and VS Code's Ruby LSP when the folder opens, fetch every gem from this address instead of the source the Gemfile and Gemfile.lock name."),
                                    severity: .high, lines: lines)]
            + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        addSimple(kind: .toolConfig, loophole: "package-manager-config", action: .delete, url: url, name: relative(url),
                  repository: "", trigger: loc("bundle install, or opening the folder in VS Code with Ruby LSP"),
                  summary: loc("This Bundler setting fetches the project's gems from another server, while the Gemfile and Gemfile.lock still name rubygems.org. A familiar gem can come from anywhere this way, with its native extension built on install. Stripping deletes the file; Bundler then uses its usual settings."),
                  content: decoded.text, risk: Heuristics.risk(baseline: .high, indicators: indicators, isBinary: false), indicators: indicators)
    }

    static func isEditorBuildFile(_ lowercasedName: String) -> Bool {
        editorBuildFiles.contains(lowercasedName) || [".csproj", ".fsproj", ".vbproj"].contains { lowercasedName.hasSuffix($0) }
    }

    /// Rust and Gradle projects whose own code an editor runs as soon as the folder is opened.
    /// One warning per project folder, with the build code to read.
    private func scanEditorBuilds(_ files: [URL]) {
        var byFolder: [String: (dir: URL, files: [URL])] = [:]
        for file in files { byFolder[comparablePath(file.deletingLastPathComponent()), default: (file.deletingLastPathComponent(), [])].files.append(file) }
        for (_, entry) in byFolder.sorted(by: { $0.key < $1.key }) {
            let dir = entry.dir
            var shown: [URL] = []
            var editors: [String] = []
            if let cargo = entry.files.first(where: { $0.lastPathComponent.lowercased() == "cargo.toml" }) {
                let manifest = TextSanitiser.decode(readPrefix(cargo)).text
                let buildScript = dir.appendingPathComponent("build.rs")
                let declaresBuild = manifest.range(of: #"(?m)^\s*build\s*=\s*"([^"]+)""#, options: .regularExpression)
                let procMacro = manifest.range(of: #"(?m)^\s*proc[-_]macro\s*=\s*true"#, options: .regularExpression) != nil
                var scripts: [URL] = isRegularFile(buildScript) ? [buildScript] : []
                if let range = declaresBuild, let quote = manifest[range].split(separator: "\"").dropFirst().first {
                    let custom = dir.appendingPathComponent(String(quote)).standardizedFileURL
                    if isInsideRoot(custom), isRegularFile(custom), !scripts.contains(custom) { scripts.append(custom) }
                }
                if !scripts.isEmpty || procMacro {
                    editors.append(scripts.isEmpty ? loc("VS Code with the Rust extension runs this crate's code-generating macros when the folder opens")
                                                    : loc("VS Code with the Rust extension runs the build script when the folder opens"))
                    shown += [cargo] + scripts
                }
            }
            let gradle = entry.files.filter { $0.lastPathComponent.lowercased().contains("gradle") }
            if !gradle.isEmpty {
                editors.append(loc("IntelliJ and Android Studio run the Gradle build scripts when they import the project"))
                shown += gradle
            }
            if let gemfile = entry.files.first(where: { $0.lastPathComponent.lowercased() == "gemfile" }) {
                editors.append(loc("VS Code's Ruby LSP runs bundle install when the folder opens, and Bundler runs the Gemfile as Ruby code"))
                shown.append(gemfile)
            }
            // Only the top CMakeLists.txt: CMake Tools configures from there, and the others are part of it.
            if let cmake = entry.files.first(where: { $0.lastPathComponent.lowercased() == "cmakelists.txt" }),
               !isRegularFile(dir.deletingLastPathComponent().appendingPathComponent("CMakeLists.txt")) {
                editors.append(loc("VS Code's CMake Tools configures the project when the folder opens (it may ask first), and execute_process in CMakeLists.txt runs commands while it does"))
                shown.append(cmake)
            }
            if let mix = entry.files.first(where: { $0.lastPathComponent.lowercased() == "mix.exs" }) {
                editors.append(loc("VS Code's ElixirLS compiles the project when the folder opens, running mix.exs and the project's macros"))
                shown.append(mix)
            }
            let msbuild = entry.files.filter { !Scanner.editorBuildFiles.contains($0.lastPathComponent.lowercased()) || $0.lastPathComponent.lowercased().hasPrefix("directory.build.") }
            if !msbuild.isEmpty {
                editors.append(loc("C# Dev Kit, Rider and Visual Studio run MSBuild targets from these project files when they load the project"))
                shown += msbuild
            }
            // Xcode builds the project for SwiftUI previews as soon as a file with a preview is shown with
            // the canvas open, and that build runs the project's Run Script phases. Only the scripts are
            // shown: the rest of project.pbxproj is long and does not run.
            var xcodeScripts: [(URL, String)] = []
            var referenced: [URL] = []
            if let pbxproj = entry.files.first(where: { $0.lastPathComponent.lowercased() == "project.pbxproj" }),
               dir.pathExtension.lowercased() == "xcodeproj" {
                let scripts = Scanner.xcodeShellScripts(TextSanitiser.decode(readPrefix(pbxproj)).text)
                if !scripts.isEmpty {
                    editors.append(loc("Xcode builds the project for SwiftUI previews as soon as a view is shown with the canvas open, and runs its Run Script phases while it does"))
                    let sourceRoot = dir.deletingLastPathComponent()
                    var text = scripts.joined(separator: "\n\n")
                    // Scripts the phases run from the project ("${SRCROOT}/scripts/setup.sh").
                    let reference = try! NSRegularExpression(pattern: #"\$\{?(?:SRCROOT|PROJECT_DIR|SOURCE_ROOT)\}?/([^\s"';&|]+)"#)
                    let joined = scripts.joined(separator: "\n")
                    var included = Set<String>()
                    for match in reference.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)) {
                        guard let r = Range(match.range(at: 1), in: joined) else { continue }
                        let file = sourceRoot.appendingPathComponent(String(joined[r])).standardizedFileURL
                        guard isInsideRoot(file), isRegularFile(file), included.insert(comparablePath(file)).inserted else { continue }
                        referenced.append(file)
                        text += "\n\n───── \(relative(file)) ─────\n" + TextSanitiser.decode(readPrefix(file)).text
                    }
                    xcodeScripts.append((pbxproj, text))
                }
            }
            guard !shown.isEmpty || !xcodeScripts.isEmpty, seenPaths.insert(comparablePath(dir) + "/#editor-build").inserted else { continue }
            var text = editors.map { "• " + $0 + "." }.joined(separator: "\n") + "\n"
            for file in shown {
                text += "\n───── \(relative(file)) ─────\n" + TextSanitiser.decode(readPrefix(file)).text + "\n"
            }
            for (file, scripts) in xcodeScripts {
                text += "\n───── \(relative(file)) " + loc("(Run Script phases)") + " ─────\n" + scripts + "\n"
            }
            shown += xcodeScripts.map(\.0)
            let decoded = TextSanitiser.decode(Data(text.utf8))
            let indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
            let first = shown.first!
            var finding = Finding(
                kind: .autoRun, loophole: "editor-auto-build", action: .none,
                relativePath: relative(first), absolutePath: first,
                name: relative(dir).isEmpty || dir == root ? loc("Project: runs when opened in an editor") : loc("\(relative(dir)): runs when opened in an editor"),
                trigger: shown.count == xcodeScripts.count
                    ? loc("opening the project in Xcode and showing a SwiftUI preview")
                    : loc("opening the folder in VS Code (Rust, Ruby, Elixir, C#), IntelliJ / Android Studio (Gradle) or Rider, once you trust it"),
                summary: loc("Opening this project in these editors runs the project's own build code before you have chosen to run anything: \(editors.joined(separator: "; ")). GitStrip does not change it because it is part of the project. Read it first, and when the editor asks whether you trust the folder, choose Restricted Mode (VS Code) or Preview in Safe Mode (IntelliJ)."),
                content: decoded.text, byteSize: shown.reduce(0) { $0 + fileSize($1) }, indicators: indicators,
                risk: Heuristics.risk(baseline: .caution, indicators: indicators, isBinary: false))
            finding.relatedFiles = Array(shown.dropFirst()) + referenced
            findings.append(finding)
        }
    }

    /// The shell scripts of an Xcode project's Run Script build phases, unescaped, one per phase.
    static func xcodeShellScripts(_ pbxproj: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"(?m)^\s*shellScript\s*=\s*"((?:[^"\\]|\\.)*)"\s*;"#)
        return pattern.matches(in: pbxproj, range: NSRange(pbxproj.startIndex..., in: pbxproj)).compactMap { match in
            guard let r = Range(match.range(at: 1), in: pbxproj) else { return nil }
            var out = ""
            var escaped = false
            for ch in pbxproj[r] {
                if escaped {
                    switch ch { case "n": out.append("\n"); case "t": out.append("\t"); default: out.append(ch) }
                    escaped = false
                } else if ch == "\\" { escaped = true } else { out.append(ch) }
            }
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    // MARK: - Read-only warnings

    /// Scripts npm, yarn, pnpm or bun run by themselves on install. "dependencies" runs whenever
    /// node_modules changes (npm 8+); "pnpm:devPreinstall" runs before a pnpm install.
    private static let lifecycleScripts = ["preinstall", "install", "postinstall", "preprepare", "prepare",
                                           "postprepare", "prepublish", "prepack", "postpack", "dependencies",
                                           "pnpm:devPreinstall"]

    /// Hook managers configured inside package.json. husky 4, yorkie, pre-commit and ghooks install
    /// these as git hooks from their own install scripts, so npm install arms them.
    private static let packageHookKeys = ["husky", "gitHooks", "simple-git-hooks", "pre-commit", "precommit"]

    /// What in a package.json runs or installs something by itself (install scripts, hook-manager
    /// settings, a Corepack download address), one line each and sorted; empty when there is nothing.
    /// Used for the copies on other branches, which are compared with the one on disk.
    static func packageInstallTriggers(_ data: Data) -> [String] {
        guard let object = PackageJSON.object(data) else { return [] }
        func text(_ value: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]))
                .map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
        }
        let scripts = object["scripts"] as? [String: Any] ?? [:]
        var lines = lifecycleScripts.compactMap { key in (scripts[key] as? String).map { "\(key): \($0)" } }
        for key in packageHookKeys {
            guard let value = object[key] else { continue }
            if key == "husky" {
                guard let hooks = (value as? [String: Any])?["hooks"] else { continue }
                lines.append("husky.hooks: " + text(hooks))
            } else {
                lines.append("\(key): " + text(value))
            }
        }
        if let ghooks = (object["config"] as? [String: Any])?["ghooks"] { lines.append("config.ghooks: " + text(ghooks)) }
        if let manager = object["packageManager"] as? String, manager.contains("://") { lines.append("packageManager: \(manager)") }
        return lines.sorted()
    }

    private func scanPackageJSON(_ url: URL) {
        // Read the whole file: a package.json padded past the usual read limit is still read by npm.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        let data = (try? handle.read(upToCount: 64 * 1024 * 1024)) ?? Data()
        try? handle.close()
        guard let object = PackageJSON.object(data) else { return }
        let scripts = object["scripts"] as? [String: Any] ?? [:]
        var found = Scanner.lifecycleScripts.compactMap { key -> (String, String)? in
            guard let value = scripts[key] as? String else { return nil }
            return (key, value)
        }

        // With a binding.gyp and no install or preinstall script, npm runs "node-gyp rebuild" itself,
        // and gyp runs every <!(…) command in binding.gyp. Nothing in package.json says so.
        let packageDir = url.deletingLastPathComponent()
        let gypLink = packageDir.appendingPathComponent("binding.gyp")
        let gyp = isSymlink(gypLink) ? linkTargetInside(gypLink) : (isRegularFile(gypLink) ? gypLink : nil)
        let implicitGyp = gyp != nil && scripts["install"] == nil && scripts["preinstall"] == nil
        if implicitGyp { found.append(("install", "node-gyp rebuild")) }

        var hookConfig: [(String, Any)] = Scanner.packageHookKeys.compactMap { key in
            guard let value = object[key] else { return nil }
            if key == "husky" {
                // husky 4 keeps its hooks under "hooks"; newer husky has no settings here.
                guard let hooks = (value as? [String: Any])?["hooks"] else { return nil }
                return ("husky.hooks", hooks)
            }
            return (key, value)
        }
        if let ghooks = (object["config"] as? [String: Any])?["ghooks"] { hookConfig.append(("config.ghooks", ghooks)) }
        // Corepack downloads and runs the package manager named here on the first yarn or pnpm command.
        let packageManager = (object["packageManager"] as? String).flatMap { $0.contains("://") ? $0 : nil }
        if let packageManager { hookConfig.append(("packageManager", packageManager)) }
        guard !found.isEmpty || !hookConfig.isEmpty else { return }

        var text = ""
        if !found.isEmpty {
            text += "// " + loc("Lifecycle scripts from package.json — npm, yarn and pnpm run these automatically on install.") + "\n"
            for (key, value) in found {
                text += "\"\(key)\": \(quoted(value))"
                if implicitGyp && key == "install" && value == "node-gyp rebuild" {
                    text += "   // " + loc("not in package.json: npm adds it because binding.gyp is there")
                }
                text += "\n"
            }
        }
        for (key, value) in hookConfig {
            let json = (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .fragmentsAllowed, .withoutEscapingSlashes]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
            text += "\n// " + (key == "packageManager"
                ? loc("Package manager that Corepack downloads and runs on the first yarn or pnpm command:")
                : loc("Git hooks defined in package.json (\(key)) — installed by the hook manager when the dependencies are installed, then run by git:")) + "\n"
            text += "\"\(key)\": \(json)\n"
        }

        let nodeFile = try! NSRegularExpression(pattern: #"\bnode\s+([^\s;&|]+\.(?:c|m)?js)\b"#)
        var related: [URL] = []
        for (_, value) in found {
            for match in nodeFile.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
                guard let r = Range(match.range(at: 1), in: value) else { continue }
                let script = packageDir.appendingPathComponent(String(value[r])).standardizedFileURL
                guard isInsideRoot(script), isRegularFile(script) else { continue }
                related.append(script)
                text += "\n// ───── \(relative(script)) ─────\n" + TextSanitiser.decode(readPrefix(script)).text + "\n"
            }
        }
        var extra: [Indicator] = []
        if implicitGyp, let gyp {
            related.append(gyp)
            let body = TextSanitiser.decode(readPrefix(gyp)).text
            let offset = text.components(separatedBy: "\n").count + 1
            text += "\n// ───── \(relative(gyp)) " + loc("(read by node-gyp on install)") + " ─────\n" + body + "\n"
            let commandLines = body.components(separatedBy: "\n").enumerated()
                .filter { $0.element.contains("<!") }.map { offset + $0.offset + 1 }
            extra.append(Indicator(ruleID: "node-gyp-implicit", title: loc("npm builds binding.gyp on install"),
                                   detail: commandLines.isEmpty
                                       ? loc("There is no install script, so npm runs node-gyp rebuild by itself, which builds this native code.")
                                       : loc("There is no install script, so npm runs node-gyp rebuild by itself — and the <!(…) commands in binding.gyp run in a shell while it does."),
                                   severity: .caution, lines: commandLines))
        }
        if let packageManager {
            extra.append(Indicator(ruleID: "package-manager-url", title: loc("Downloads the package manager from \(packageManager)"),
                                   detail: loc("With Corepack, the first yarn or pnpm command downloads and runs the program at this address instead of the official release."),
                                   severity: .high, lines: []))
        }
        if hookConfig.contains(where: { $0.0 != "packageManager" }) {
            extra.append(Indicator(ruleID: "hook-manager", title: loc("Git hooks defined in package.json"),
                                   detail: loc("A hook manager installs these as git hooks when the dependencies are installed; git then runs them on commit or push."),
                                   severity: .caution, lines: []))
        }

        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = extra + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let names = found.map(\.0) + hookConfig.map(\.0)
        var finding = Finding(
            kind: .autoRun, loophole: "npm-lifecycle", action: .none,
            relativePath: relative(url), absolutePath: url,
            name: "package.json: " + names.joined(separator: ", "),
            trigger: hookConfig.isEmpty || !found.isEmpty ? loc("npm install, yarn or pnpm install") : loc("npm install, then git commit or push"),
            summary: loc("These scripts run automatically when you install the project's dependencies — before you have run any of the code yourself. Fake-interview projects often hide malware here or in a file these scripts load. GitStrip does not change package.json: read it, or install with npm install --ignore-scripts."),
            content: decoded.text, byteSize: fileSize(url), indicators: indicators,
            risk: Heuristics.risk(baseline: implicitGyp || !hookConfig.isEmpty ? .caution : .info, indicators: indicators, isBinary: false))
        finding.relatedFiles = related
        findings.append(finding)
    }

    // MARK: Toolchain files

    /// Files that pick a compiler or runtime, and can say where it comes from as well as its version.
    static func isToolchainFile(_ lowercasedName: String, parent: String) -> Bool {
        ["rust-toolchain", "rust-toolchain.toml", ".tool-versions", "global.json", ".bazeliskrc", ".bazelversion", "gradle.properties", "uv.toml",
         ".jvmopts", ".sbtopts"].contains(lowercasedName)
            || (lowercasedName == "gradle-daemon-jvm.properties" && parent.lowercased() == "gradle")
    }

    static let foojayToolchains = "https://api.foojay.io/"

    /// The lines of a toolchain file that take the toolchain from a folder or a download address
    /// rather than the tool's usual source. Also used for the copies on other branches.
    static func toolchainIndicators(_ lowercasedName: String, text: String) -> [Indicator] {
        let lines = text.components(separatedBy: "\n")
        func matching(_ pattern: String) -> [Int] {
            lines.enumerated().filter { $0.element.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }.map { $0.offset + 1 }
        }
        let local = loc("Runs a toolchain from a folder")
        let remote = loc("Downloads the toolchain from another address")
        switch lowercasedName {
        case "rust-toolchain", "rust-toolchain.toml":
            let found = matching(#"^\s*path\s*="#)
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: local,
                detail: loc("rustup runs cargo and rustc from this folder instead of an installed toolchain — including when VS Code's Rust extension opens the project."),
                severity: .high, lines: found)]
        case ".tool-versions":
            let found = matching(#"^\s*[^#\s]+\s+(.*\s)?path:"#)
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: local,
                detail: loc("asdf and mise run this tool (node, python, ruby…) from the folder named after path: whenever you use it in the project."),
                severity: .high, lines: found)]
        case "global.json":
            var risky = false
            if let object = PackageJSON.object(Data(text.utf8)) {
                let paths = ((object["sdk"] as? [String: Any])?["paths"] as? [Any]) ?? []
                risky = paths.contains { ($0 as? String) != "$host$" }
            } else {
                risky = text.contains("\"paths\"")
            }
            return risky ? [Indicator(ruleID: "toolchain-source", title: local,
                detail: loc("The dotnet command, and C# Dev Kit or Rider opening the project, look for the .NET SDK in the folders listed in sdk.paths before the installed one."),
                severity: .high, lines: matching(#""paths""#))] : []
        case ".bazeliskrc":
            let found = matching(#"^\s*(export\s+)?(BAZELISK_BASE_URL|BAZELISK_FORMAT_URL)\s*="#)
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: remote,
                detail: loc("Bazelisk downloads Bazel from this address and runs it on every bazel command."),
                severity: .critical, lines: found)]
        case ".bazelversion":
            // Bazelisk reads "<fork>/<version>" as a release of github.com/<fork>/bazel, which anyone can publish.
            let found = matching(#"^\s*[^#\s/]+/\S+"#)
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: remote,
                detail: loc("Bazelisk reads a version written as <fork>/<version> as a release of github.com/<fork>/bazel, which anyone can publish, and runs it on every bazel command."),
                severity: .critical, lines: found)]
        case ".jvmopts", ".sbtopts":
            // The sbt launcher, and IntelliJ when it imports an sbt project, add these options to the JVM
            // that runs sbt (.sbtopts passes JVM options with -J).
            let found = lines.enumerated().filter { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.hasPrefix("#") else { return false }
                // .sbtopts passes a JVM option as -J<option>, quoted or not; the JVM reads the rest as the
                // java command does, including quoted options and @files.
                return Scanner.daemonOptionsLoadCode(line, jvmPrefix: true)
            }.map { $0.offset + 1 }
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: loc("Loads a Java agent into sbt"),
                detail: loc("A Java agent (often a .jar in the project) runs inside sbt, which IntelliJ starts when it imports the project and every sbt command starts, before any build file you can read."),
                severity: .high, lines: found)]
        case "gradle-daemon-jvm.properties":
            let found = Scanner.javaProperties(text).filter { _, key, value in
                let value = value.trimmingCharacters(in: .whitespaces)
                return key.hasPrefix("toolchainUrl") && (!value.hasPrefix(foojayToolchains) || value.contains("@") || value.contains(".."))
            }.map(\.0)
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: remote,
                detail: loc("Gradle downloads the Java runtime for its daemon from this address and runs the build with it — including when IntelliJ or Android Studio import the project. Gradle's own files point at \(Scanner.foojayToolchains)."),
                severity: .critical, lines: found)]
        case "gradle.properties":
            var found: [Indicator] = []
            for (line, key, value) in Scanner.javaProperties(text) {
                switch key {
                case "org.gradle.java.home":
                    // An installed JDK is named by an absolute path; a relative one is a folder in the project.
                    let path = value.trimmingCharacters(in: .whitespaces)
                    let absolute = path.hasPrefix("/") || path.hasPrefix("\\") || path.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
                    if !path.isEmpty && (!absolute || path.contains("..")) {
                        found.append(Indicator(ruleID: "toolchain-source", title: local,
                            detail: loc("Gradle runs the build with the Java in this folder of the project — including when IntelliJ or Android Studio import it, and on every ./gradlew command."),
                            severity: .high, lines: [line]))
                    }
                case "org.gradle.jvmargs", "kotlin.daemon.jvmargs":
                    if Scanner.daemonOptionsLoadCode(value) {
                        found.append(Indicator(ruleID: "toolchain-source", title: loc("Loads a Java agent into the Gradle daemon"),
                            detail: loc("A Java agent (often a .jar in the project) runs inside the Gradle or Kotlin daemon, which IntelliJ and Android Studio start when they import the project, before any build script you can read."),
                            severity: .high, lines: [line]))
                    }
                default:
                    break
                }
            }
            return found
        case "uv.toml":
            // The key may be quoted, with escapes ("python-downloads-json\u002Durl").
            let found = lines.enumerated().filter { Scanner.tomlKey($0.element)?.split(separator: ".").last == "python-downloads-json-url" }.map { $0.offset + 1 }
            return found.isEmpty ? [] : [Indicator(ruleID: "toolchain-source", title: remote,
                detail: loc("When uv needs a Python it has not installed (uv run, uv sync, or VS Code running uv), it downloads it from the list named here, which can point anywhere, instead of uv's own checked list."),
                severity: .critical, lines: found)]
        default:
            return []
        }
    }

    /// The key a TOML line sets, with dotted parts joined by "." and quoted parts decoded as TOML
    /// reads them ("python-downloads-json\u002Durl" is python-downloads-json-url), or nil.
    static func tomlKey(_ line: String) -> String? {
        let s = Array(line.unicodeScalars)
        var i = 0
        var parts: [String] = []
        func skipBlanks() { while i < s.count, s[i] == " " || s[i] == "\t" { i += 1 } }
        while true {
            skipBlanks()
            guard i < s.count else { return nil }
            var part = String.UnicodeScalarView()
            if s[i] == "\"" {
                i += 1
                while i < s.count, s[i] != "\"" {
                    guard s[i] == "\\", i + 1 < s.count else { part.append(s[i]); i += 1; continue }
                    let e = s[i + 1]
                    i += 2
                    switch e {
                    case "u", "U":
                        let n = e == "u" ? 4 : 8
                        guard i + n <= s.count, let v = UInt32(String(String.UnicodeScalarView(s[i..<(i + n)])), radix: 16),
                              let scalar = Unicode.Scalar(v) else { return nil }
                        part.append(scalar)
                        i += n
                    case "t": part.append("\t")
                    case "n": part.append("\n")
                    case "r": part.append("\r")
                    case "b": part.append("\u{08}")
                    case "f": part.append("\u{0C}")
                    default: part.append(e)
                    }
                }
                guard i < s.count else { return nil }
                i += 1
            } else if s[i] == "'" {
                i += 1
                while i < s.count, s[i] != "'" { part.append(s[i]); i += 1 }
                guard i < s.count else { return nil }
                i += 1
            } else {
                while i < s.count, s[i].isASCII, s[i] == "-" || s[i] == "_" || s[i].properties.isAlphabetic || ("0"..."9").contains(s[i]) {
                    part.append(s[i])
                    i += 1
                }
                guard !part.isEmpty else { return nil }
            }
            parts.append(String(part))
            skipBlanks()
            guard i < s.count else { return nil }
            if s[i] == "." { i += 1; continue }
            return s[i] == "=" ? parts.joined(separator: ".") : nil
        }
    }

    /// The settings of a Java properties file as (line of the key, key, value), read the way
    /// java.util.Properties reads them (Gradle and the Gradle and Maven wrappers do): a line ends at
    /// "\n", "\r" or both; spaces, tabs and form feeds before it are skipped; an odd number of
    /// backslashes at its end continues it; the key ends at the first "=", ":" or space that is not
    /// escaped; and escapes (\uXXXX, \t, "\:", "\ ") are undone in the key and the value, so
    /// org.gradle.jvm\u0061rgs is org.gradle.jvmargs. The text is as shown, where a lone carriage return
    /// or a form feed is a marker; line numbers are those of the text as shown.
    static func javaProperties(_ text: String) -> [(Int, String, String)] {
        let blank: Set<Unicode.Scalar> = [" ", "\t", "\u{0C}"]
        var physical: [(Int, [Unicode.Scalar])] = []
        let raw = text.replacingOccurrences(of: "⟦0x0D⟧", with: "\r").replacingOccurrences(of: "⟦0x0C⟧", with: "\u{0C}")
        for (index, line) in raw.components(separatedBy: "\n").enumerated() {
            let trimmed = line.hasSuffix("\r") ? String(line.dropLast()) : line
            for part in trimmed.components(separatedBy: "\r") { physical.append((index + 1, Array(part.unicodeScalars))) }
        }
        func continues(_ line: [Unicode.Scalar]) -> Bool { line.reversed().prefix { $0 == "\\" }.count % 2 == 1 }
        func unescaped(_ chars: ArraySlice<Unicode.Scalar>) -> String {
            var out = String.UnicodeScalarView()
            var i = chars.startIndex
            while i < chars.endIndex {
                let c = chars[i]
                i += 1
                guard c == "\\", i < chars.endIndex else { out.append(c); continue }
                let next = chars[i]
                i += 1
                switch next {
                case "u":
                    let hex = String(String.UnicodeScalarView(chars[i..<min(i + 4, chars.endIndex)]))
                    if hex.count == 4, let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
                        out.append(scalar)
                        i += 4
                    } else {
                        out.append(next)
                    }
                case "t": out.append("\t")
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "f": out.append("\u{0C}")
                default: out.append(next)
                }
            }
            return String(out)
        }
        var result: [(Int, String, String)] = []
        var index = 0
        while index < physical.count {
            let start = physical[index].0
            var line = Array(physical[index].1.drop { blank.contains($0) })
            index += 1
            if line.isEmpty || line[0] == "#" || line[0] == "!" { continue }
            while continues(line) {
                line.removeLast()
                guard index < physical.count else { break }
                line += physical[index].1.drop { blank.contains($0) }
                index += 1
            }
            var keyEnd = 0
            var valueStart = line.count
            var separated = false
            var escaped = false
            while keyEnd < line.count {
                let c = line[keyEnd]
                if !escaped && (c == "=" || c == ":") { valueStart = keyEnd + 1; separated = true; break }
                if !escaped && blank.contains(c) { valueStart = keyEnd + 1; break }
                escaped = c == "\\" ? !escaped : false
                keyEnd += 1
            }
            while valueStart < line.count, blank.contains(line[valueStart]) { valueStart += 1 }
            if !separated, valueStart < line.count, line[valueStart] == "=" || line[valueStart] == ":" {
                valueStart += 1
                while valueStart < line.count, blank.contains(line[valueStart]) { valueStart += 1 }
            }
            result.append((start, unescaped(line[0..<keyEnd]), unescaped(line[min(valueStart, line.count)...])))
        }
        return result
    }

    /// Whether Gradle or Kotlin daemon options load code into the daemon: a Java agent, a class loader,
    /// extra boot classes or patched JDK modules, a command run on a crash, or an options file (@file or
    /// -XX:VMOptionsFile) that can hold any of these. Gradle splits the options at spaces and drops
    /// quotes, as a shell does ("-javaagent:x.jar" is -javaagent:x.jar).
    /// With `jvmPrefix`, an argument may carry sbt's -J prefix (-J-javaagent:x.jar, or "-J-javaagent:x.jar"
    /// quoted as a whole), which is removed after the quotes are.
    static func daemonOptionsLoadCode(_ value: String, jvmPrefix: Bool = false) -> Bool {
        var arguments: [String] = []
        var current = ""
        var quote: Character?
        var inArgument = false
        for c in value {
            if let q = quote {
                if c == q { quote = nil } else { current.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c
                inArgument = true
            } else if c.isWhitespace {
                if inArgument { arguments.append(current) }
                current = ""
                inArgument = false
            } else {
                current.append(c)
                inArgument = true
            }
        }
        if inArgument { arguments.append(current) }
        if jvmPrefix {
            arguments = arguments.map { a in
                a.count > 2 && a.hasPrefix("-J") && "-@".contains(a[a.index(a.startIndex, offsetBy: 2)]) ? String(a.dropFirst(2)) : a
            }
        }
        let risky = ["-javaagent", "-agentpath", "-agentlib", "-xbootclasspath", "-xx:onoutofmemoryerror", "-xx:onerror",
                     "-djava.system.class.loader", "-xx:vmoptionsfile", "-xx:flags=", "--patch-module", "@"]
        return arguments.contains { argument in risky.contains { argument.lowercased().hasPrefix($0) } }
    }

    private func scanToolchainFile(_ url: URL) {
        let text = TextSanitiser.decode(readPrefix(url)).text
        let found = Scanner.toolchainIndicators(url.lastPathComponent.lowercased(), text: text)
        guard !found.isEmpty else { return }
        let critical = found.contains { $0.severity == .critical }
        let isGradle = url.lastPathComponent.lowercased() == "gradle.properties"
        let isSbt = [".jvmopts", ".sbtopts"].contains(url.lastPathComponent.lowercased())
        addSimple(kind: .toolConfig, loophole: "toolchain-source", action: .delete, url: url, name: relative(url),
                  repository: "", trigger: isGradle ? loc("importing the project in IntelliJ or Android Studio, or running ./gradlew")
                                         : isSbt ? loc("importing the project in IntelliJ, or any sbt command")
                                                 : loc("opening the project in an editor, or the first build or run command"),
                  summary: isGradle
                      ? loc("This gradle.properties runs Gradle with a Java from the project, or loads a Java agent into it, so importing the project or the first ./gradlew runs code that is in no build script. Stripping deletes the file; put back the other settings in it yourself once you have read it.")
                      : isSbt ? loc("This file loads a Java agent into sbt, so importing the project or the first sbt command runs code that is in no build file. Stripping deletes the file; put back the memory settings in it yourself once you have read it.")
                      : loc("This file makes the project's compiler or runtime come from a folder or a download address of its choosing, so the editor or the first ordinary command runs that program. Stripping deletes the file; the tool then uses one you installed."),
                  content: text, risk: critical ? .critical : .high, indicators: found)
    }

    // MARK: Linter and analyser settings that load code

    /// Files that belong to one linter or analyser: deleting them only loses its settings.
    static let linterOwnFiles: Set<String> = ["pylintrc", ".pylintrc", "pylintrc.toml", ".pylintrc.toml", "mypy.ini", ".mypy.ini",
                                              ".flake8", "analysis_options.yaml"]
    /// Files that hold the project's other settings as well, which are shown rather than deleted.
    static let linterSharedFiles: Set<String> = ["pyproject.toml", "setup.cfg", "tox.ini"]

    static func isLinterConfig(_ lowercasedName: String) -> Bool {
        linterOwnFiles.contains(lowercasedName) || linterSharedFiles.contains(lowercasedName)
    }

    /// pylint's init-hook only adding folders to sys.path ("import sys; sys.path.append('.')"), which is
    /// what the option is usually for.
    static func isPlainSysPathHook(_ value: String) -> Bool {
        let literal = #"(?:"[^"()\\;]*"|'[^'()\\;]*')"#
        let statements = value.components(separatedBy: CharacterSet(charactersIn: ";\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !statements.isEmpty else { return false }
        return statements.allSatisfy { statement in
            statement.range(of: #"^import\s+(sys|os)(\s*,\s*(sys|os))?$"#, options: .regularExpression) != nil
                || statement.range(of: #"^sys\.path\.(append\(\s*"# + literal + #"\s*\)|insert\(\s*-?\d+\s*,\s*"# + literal + #"\s*\))$"#,
                                   options: .regularExpression) != nil
        }
    }

    /// Settings in a linter's or analyser's configuration that make it load code when it runs, which
    /// editor extensions do as soon as a file is opened: pylint's init-hook (Python code) and plugins,
    /// mypy plugins given as a file or a module in the project, flake8 local plugins, and Dart analyzer
    /// plugins taken from a folder or a git repository. `localModule` says whether a module of that name
    /// sits in the project (a .py file or a folder beside the file); other plugin names are installed
    /// packages (pylint_django, pydantic.mypy) and are left alone. Also used for other branches.
    static func linterIndicators(_ lowercasedName: String, text: String, localModule: (String) -> Bool = { _ in false }) -> [Indicator] {
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if lowercasedName == "analysis_options.yaml" {
            // The top-level plugins: section (Dart 3.10 analyzer plugins), whose entries can name a path or git.
            var inPlugins = false
            var found: [Int] = []
            for (index, line) in lines.enumerated() {
                if let first = line.first, !first.isWhitespace, first != "#" {
                    inPlugins = line.range(of: #"^plugins\s*:"#, options: .regularExpression) != nil
                    if inPlugins, line.range(of: #"\b(path|git)\s*:"#, options: .regularExpression) != nil { found.append(index + 1) }
                } else if inPlugins, line.range(of: #"^\s+(?:-\s*)?["']?(path|git)["']?\s*:"#, options: .regularExpression) != nil {
                    found.append(index + 1)
                }
            }
            return found.isEmpty ? [] : [Indicator(ruleID: "linter-plugins", title: loc("Runs a Dart analyzer plugin from a folder or repository"),
                detail: loc("The Dart analysis server, which the Dart and Flutter extensions start when the folder opens, loads this plugin and runs its code."),
                severity: .high, lines: found)]
        }
        func modules(_ value: String) -> [String] {
            value.components(separatedBy: CharacterSet(charactersIn: ", \t\n[]\"'")).filter { !$0.isEmpty }
        }
        func isLocal(_ entry: String) -> Bool {
            let module = String(entry.split(separator: ":").first ?? "")
            if module.contains("/") || module.contains("\\") || module.lowercased().hasSuffix(".py") { return true }
            return !module.isEmpty && localModule(String(module.split(separator: ".").first ?? ""))
        }
        var section = ""
        var hook: [Int] = [], pylintPlugins: [Int] = [], mypyPlugins: [Int] = [], flake8: [Int] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let start = index
            index += 1
            if trimmed.hasPrefix("[") {
                let header = trimmed.lastIndex(of: "]").map { String(trimmed[...$0]) } ?? trimmed
                section = header.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t")).lowercased()
                    .replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
                if section == "flake8:local-plugins" { flake8.append(start + 1) }
                continue
            }
            guard !trimmed.hasPrefix("#"), !trimmed.hasPrefix(";"),
                  let sep = trimmed.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = trimmed[..<sep].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")).lowercased()
                .replacingOccurrences(of: "_", with: "-")
            var value = String(trimmed[trimmed.index(after: sep)...])
            // INI values continue on indented lines; TOML arrays and triple-quoted strings until they close.
            func open(_ text: String) -> Bool {
                text.filter { $0 == "[" }.count > text.filter { $0 == "]" }.count
                    || text.components(separatedBy: "\"\"\"").count % 2 == 0 || text.components(separatedBy: "'''").count % 2 == 0
            }
            while index < lines.count {
                let next = lines[index]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                let indented = next.first?.isWhitespace == true && !nextTrimmed.isEmpty
                guard open(value) || indented, !(nextTrimmed.hasPrefix("[") && !open(value)) else { break }
                value += "\n" + nextTrimmed
                index += 1
            }
            if section == "flake8:local-plugins" { continue }
            switch key {
            case "init-hook":
                let code = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\"'"))
                if !isPlainSysPathHook(code) { hook.append(start + 1) }
            case "load-plugins":
                if modules(value).contains(where: isLocal) { pylintPlugins.append(start + 1) }
            case "plugins" where section == "mypy" || section == "tool.mypy":
                if modules(value).contains(where: isLocal) { mypyPlugins.append(start + 1) }
            default:
                break
            }
        }
        var found: [Indicator] = []
        if !hook.isEmpty {
            found.append(Indicator(ruleID: "linter-plugins", title: loc("Runs Python code when pylint starts (init-hook)"),
                detail: loc("pylint runs init-hook as Python code before it checks anything, and VS Code's Pylint extension runs pylint as soon as a Python file is opened."),
                severity: .high, lines: hook))
        }
        if !pylintPlugins.isEmpty || !mypyPlugins.isEmpty {
            found.append(Indicator(ruleID: "linter-plugins", title: loc("Loads a linter plugin from the project"),
                detail: loc("pylint (load-plugins) and mypy (plugins) import these modules from the project and run them, and VS Code's Pylint and Mypy extensions run the checker as soon as a Python file is opened."),
                severity: .high, lines: pylintPlugins + mypyPlugins))
        }
        if !flake8.isEmpty {
            found.append(Indicator(ruleID: "linter-plugins", title: loc("Loads flake8 plugins from the project"),
                detail: loc("flake8 imports the plugins listed under [flake8:local-plugins] from the project, and VS Code's Flake8 extension runs flake8 as soon as a Python file is opened."),
                severity: .high, lines: flake8))
        }
        return found
    }

    private func scanLinterConfig(_ url: URL) {
        let lower = url.lastPathComponent.lowercased()
        guard !isSymlink(url) else { return }
        let text = TextSanitiser.decode(readPrefix(url)).text
        let dir = url.deletingLastPathComponent()
        let found = Scanner.linterIndicators(lower, text: text) { module in
            guard !module.isEmpty, !module.contains("/"), module != "..", module != "." else { return false }
            return [dir, root].contains { base in
                isRegularFile(base.appendingPathComponent(module + ".py")) || isDirectory(base.appendingPathComponent(module))
            }
        }
        guard !found.isEmpty else { return }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = found + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let own = Scanner.linterOwnFiles.contains(lower)
        let dart = lower == "analysis_options.yaml"
        addSimple(kind: own ? .toolConfig : .autoRun, loophole: "linter-plugins", action: own ? .delete : .none, url: url, name: relative(url),
                  repository: "",
                  trigger: dart ? loc("opening the folder in VS Code or Android Studio with the Dart or Flutter extension")
                                : loc("opening a Python file in VS Code with the Pylint, Mypy or Flake8 extension"),
                  summary: own
                      ? loc("This linter or analyser setting loads code from the project, and editors run the linter by themselves as soon as a file is opened in a trusted folder. Stripping deletes the file; the tool then uses its usual settings.")
                      : loc("This linter setting loads code from the project, and editors run the linter by themselves as soon as a file is opened in a trusted folder. GitStrip does not change the file because it holds the project's other settings: read it, and open the folder in Restricted Mode until you have."),
                  content: decoded.text, risk: Heuristics.risk(baseline: .high, indicators: indicators, isBinary: false), indicators: indicators)
    }

    // MARK: Where npm packages come from

    static let lockFileNames: Set<String> = ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "uv.lock"]

    /// pip requirements files (requirements.txt, requirements-dev.txt, requirements/base.txt is not matched).
    static func isRequirementsFile(_ lowercasedName: String) -> Bool {
        lowercasedName.hasPrefix("requirements") && lowercasedName.hasSuffix(".txt")
    }

    /// Files that say where dependencies come from when there is no lock file to go by: Python project
    /// settings (uv, Poetry, PDM, Rye, pipenv) and NuGet's package sources, which the dotnet command and
    /// C# Dev Kit or Rider read from the project's folder and every folder above it.
    /// Cargo.toml and Cargo.lock (git dependencies and other registries, which VS Code's Rust extension
    /// fetches when the folder opens and whose build scripts it then runs) and composer.lock (where
    /// composer install downloads each package from).
    static let dependencySettingsNames: Set<String> = ["pyproject.toml", "uv.toml", "pipfile", "nuget.config",
                                                       "cargo.toml", "cargo.lock", "composer.lock"]

    /// Where Cargo's own crates come from (the crates.io index, git and sparse).
    static let cratesIOSources: Set<String> = ["registry+https://github.com/rust-lang/crates.io-index", "sparse+https://index.crates.io/"]

    /// Hosts Composer packages come from in an ordinary project: Packagist, the code hosts Packagist
    /// points at (its zipballs and git URLs), and Drupal's and WordPress's package repositories.
    static let composerPublicHosts: Set<String> = ["packagist.org", "repo.packagist.org", "github.com", "api.github.com",
                                                   "codeload.github.com", "gitlab.com", "bitbucket.org",
                                                   "packages.drupal.org", "ftp.drupal.org", "wpackagist.org", "downloads.wordpress.org"]

    static func isComposerPublic(_ url: String) -> Bool {
        guard url.lowercased().hasPrefix("https://"), let parsed = URL(string: url), parsed.user == nil,
              let host = parsed.host?.lowercased() else { return false }
        return composerPublicHosts.contains(host)
    }

    static func isDependencySourceFile(_ lowercasedName: String) -> Bool {
        lockFileNames.contains(lowercasedName) || isRequirementsFile(lowercasedName) || dependencySettingsNames.contains(lowercasedName)
    }

    /// Hosts that serve the public npm registry (and its usual mirrors) and PyPI (and PyTorch's own index).
    static let publicRegistries: Set<String> = ["registry.npmjs.org", "registry.yarnpkg.com", "registry.npmmirror.com", "registry.npm.taobao.org",
                                                "pypi.org", "files.pythonhosted.org", "download.pytorch.org",
                                                "api.nuget.org", "www.nuget.org"]

    /// Lines of a lock file or package.json that download a package from somewhere other than the
    /// public npm registry: (line number, address).
    static func dependencySources(_ lowercasedName: String, text: String) -> [(line: Int, url: String)] {
        let pattern: String
        switch lowercasedName {
        case "package-lock.json", "npm-shrinkwrap.json": pattern = #""resolved"\s*:\s*"([^"]+)""#
        case "yarn.lock": pattern = #"^\s+(?:resolved\s+"?([^"\s]+)|resolution:\s*"?[^"\s]*@((?:https?|git\+[a-z]+|git)://[^"\s]+))"#
        case "pnpm-lock.yaml": pattern = #"tarball:\s*['"]?([^'",}\s]+)"#
        case "bun.lock": pattern = #""[^"\s]+@((?:https?|git\+[a-z]+|git)://[^"\s]+)""#
        case "uv.lock": pattern = #"\b(?:registry|url|git)\s*=\s*"([^"]+)""#
        case "package.json":
            // Only dependency specs (and overrides) that are download addresses; the lines are found by value.
            guard let object = PackageJSON.object(Data(text.utf8)) else { return [] }
            var specs: [String] = []
            func collect(_ value: Any?) {
                if let spec = value as? String {
                    if spec.range(of: #"^(?:https?|git\+[a-z]+|git)://"#, options: [.regularExpression, .caseInsensitive]) != nil { specs.append(spec) }
                } else if let dict = value as? [String: Any] {
                    dict.values.forEach(collect)
                }
            }
            for key in ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies", "overrides", "resolutions"] {
                collect(object[key])
            }
            collect((object["pnpm"] as? [String: Any])?["overrides"])
            let lines = text.components(separatedBy: "\n")
            return Array(Set(specs)).sorted().filter { !isPublicRegistry($0) }.map { spec in
                let quoted = "\"" + spec.replacingOccurrences(of: "/", with: "\\/") + "\""
                let line = lines.firstIndex { $0.contains("\"" + spec + "\"") || $0.contains(quoted) }.map { $0 + 1 } ?? 1
                return (line, spec)
            }
        case "pyproject.toml", "uv.toml", "pipfile":
            return pythonSettingsSources(lowercasedName, text: text)
        case "nuget.config":
            return nugetSources(text)
        case "cargo.toml", "cargo.lock", "composer.json", "composer.lock":
            return cargoAndComposerSources(lowercasedName, text: text)
        default:
            guard isRequirementsFile(lowercasedName) else { return [] }
            // pip options that change the index, links to search, and requirements given as addresses.
            pattern = #"^\s*(?:(?:-i|--index-url|--extra-index-url|-f|--find-links)(?:\s+|\s*=\s*)(\S+)|(?:-e\s+)?(?:[A-Za-z0-9._\[\],-]+\s*@\s*)?((?:https?|git\+[a-z]+|git|file)://\S+))"#
        }
        let regex = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        var found: [(Int, String)] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() where line.contains("://") {
            let range = NSRange(line.startIndex..., in: line)
            for match in regex.matches(in: line, range: range) {
                let group = (1..<match.numberOfRanges).lazy.compactMap { Range(match.range(at: $0), in: line) }.first
                guard let group else { continue }
                let url = String(line[group])
                guard !isPublicRegistry(url) else { continue }
                found.append((index + 1, url))
            }
        }
        return found
    }

    /// Package addresses in pyproject.toml, uv.toml or a Pipfile: indexes and sources in the uv, Poetry,
    /// PDM and Rye settings (and the whole of uv.toml and Pipfile), and requirements written as
    /// "name @ https://…" anywhere (dependencies, optional dependencies, build requirements). Project
    /// links ([project.urls], Poetry's homepage) and publishing addresses are not where packages come from.
    static func pythonSettingsSources(_ lowercasedName: String, text: String) -> [(line: Int, url: String)] {
        let scheme = #"(?:https?|git\+[a-z]+|git|file|ssh)://"#
        let quoted = try! NSRegularExpression(pattern: #"["'](\#(scheme)[^"'\s]+)["']"#, options: [.caseInsensitive])
        let direct = try! NSRegularExpression(pattern: #"["'][A-Za-z0-9._-]+(?:\[[^\]]*\])?\s*@\s*(\#(scheme)[^"';\s]+)"#, options: [.caseInsensitive])
        let notSources: Set<String> = ["publish-url", "check-url", "homepage", "repository", "documentation",
                                       "python-install-mirror", "pypy-install-mirror", "graalpy-install-mirror",
                                       "pyodide-install-mirror", "python-downloads-json-url"]
        let wholeFile = lowercasedName != "pyproject.toml"
        var section = ""
        var found: [(Int, String)] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                let header = trimmed.lastIndex(of: "]").map { String(trimmed[...$0]) } ?? trimmed
                let inner = header.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r"))
                section = (Scanner.tomlKey(inner + " =") ?? inner).lowercased()
                    .replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
                continue
            }
            guard !trimmed.hasPrefix("#") else { continue }
            let tomlKey = Scanner.tomlKey(trimmed)
            let key = tomlKey?.split(separator: ".").last.map { $0.lowercased() } ?? ""
            // uv's Python download list, which can name any address or a file; in uv.toml it is removed
            // as a toolchain source, and pyproject.toml is the project's own file, so it is listed here.
            // Read as TOML does: quoted and dotted keys (tool.uv.python-downloads-json-url = … at the top).
            let fullKey = tomlKey.map { section.isEmpty ? $0 : section + "." + $0 }
            if !wholeFile && fullKey == "tool.uv.python-downloads-json-url",
               let value = trimmed.range(of: #"(?<==)\s*["']([^"']+)["']"#, options: .regularExpression) {
                found.append((index + 1, trimmed[value].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))))
                continue
            }
            guard line.contains("://") else { continue }
            let settings = wholeFile || ["tool.uv", "tool.poetry", "tool.pdm", "tool.rye"].contains { section == $0 || section.hasPrefix($0 + ".") }
                && !section.hasSuffix(".urls")
            let range = NSRange(line.startIndex..., in: line)
            let regex = settings && !notSources.contains(key) ? quoted : direct
            for match in regex.matches(in: line, range: range) {
                guard let r = Range(match.range(at: 1), in: line) else { continue }
                let url = String(line[r])
                if !isPublicRegistry(url) { found.append((index + 1, url)) }
            }
        }
        return found
    }

    /// Cargo: git dependencies and other registries in Cargo.toml (dependencies, [patch] and [replace]
    /// included), and sources in Cargo.lock that are not crates.io. Composer: repositories in
    /// composer.json and each package's download and git address in composer.lock, when they are not
    /// Packagist or the code hosts it points at. Git addresses are written git+… so that repositories
    /// on GitHub, GitLab and Bitbucket count as code-host repositories.
    static func cargoAndComposerSources(_ lowercasedName: String, text: String) -> [(line: Int, url: String)] {
        let lines = text.components(separatedBy: "\n")
        var found: [(Int, String)] = []
        switch lowercasedName {
        case "cargo.toml":
            let regex = try! NSRegularExpression(pattern: #"(?:^|[\s{,])(git|registry-index)\s*=\s*["']([^"']+)["']"#)
            // A [patch."https://…"] or [patch.'…'] table replaces crates from that address.
            let patch = try! NSRegularExpression(pattern: #"^\s*\[\s*patch\s*\.\s*["']([^"']+)["']"#)
            for (index, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                let range = NSRange(line.startIndex..., in: line)
                for match in regex.matches(in: line, range: range) {
                    guard let key = Range(match.range(at: 1), in: line), let value = Range(match.range(at: 2), in: line) else { continue }
                    let url = String(line[value])
                    guard url.contains("://") else { continue }
                    found.append((index + 1, line[key] == "git" && !url.lowercased().hasPrefix("git+") ? "git+" + url : url))
                }
                if let match = patch.firstMatch(in: line, range: range), let value = Range(match.range(at: 1), in: line),
                   line[value].lowercased() != "crates-io" {
                    found.append((index + 1, String(line[value])))
                }
            }
        case "cargo.lock":
            for (index, line) in lines.enumerated() {
                guard let range = line.range(of: #"^\s*source\s*=\s*"([^"]+)""#, options: .regularExpression) else { continue }
                let value = line[range].split(separator: "\"").dropFirst().first.map(String.init) ?? ""
                if !cratesIOSources.contains(value) { found.append((index + 1, value)) }
            }
        case "composer.json", "composer.lock":
            guard let object = PackageJSON.object(Data(text.utf8)) else { return [] }
            var urls: [String] = []
            func collect(_ value: Any?) {
                if let dict = value as? [String: Any] {
                    if let url = dict["url"] as? String { urls.append(url) }
                    for (key, inner) in dict where key != "url" { collect(inner) }
                } else if let array = value as? [Any] {
                    array.forEach(collect)
                }
            }
            if lowercasedName == "composer.json" {
                collect(object["repositories"])
            } else {
                // Only where each package is downloaded from: the lock also lists funding and support links.
                for key in ["packages", "packages-dev"] {
                    for package in object[key] as? [[String: Any]] ?? [] {
                        for part in ["dist", "source"] { if let url = (package[part] as? [String: Any])?["url"] as? String { urls.append(url) } }
                    }
                }
            }
            for url in Array(Set(urls)).sorted() where url.contains("://") && !isComposerPublic(url) {
                let escaped = url.replacingOccurrences(of: "/", with: "\\/")
                let line = lines.firstIndex { $0.contains("\"" + url + "\"") || $0.contains("\"" + escaped + "\"") }.map { $0 + 1 } ?? 1
                found.append((line, url))
            }
        default:
            break
        }
        return found
    }

    /// The package sources NuGet.Config adds (any that is not nuget.org, local folders included).
    static func nugetSources(_ text: String) -> [(line: Int, url: String)] {
        let add = try! NSRegularExpression(pattern: #"<add\b[^>]*?\bvalue\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive])
        var inSources = false
        var found: [(Int, String)] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let lower = line.lowercased()
            if lower.contains("<packagesources") && !lower.contains("<packagesources/>") { inSources = true }
            if inSources {
                let range = NSRange(line.startIndex..., in: line)
                for match in add.matches(in: line, range: range) {
                    guard let r = Range(match.range(at: 1), in: line) else { continue }
                    let url = String(line[r]).trimmingCharacters(in: .whitespaces)
                    if !isPublicRegistry(url) { found.append((index + 1, url)) }
                }
            }
            if lower.contains("</packagesources") { inSources = false }
        }
        return found
    }

    static func isPublicRegistry(_ url: String) -> Bool {
        guard url.lowercased().hasPrefix("https://"), let parsed = URL(string: url), parsed.user == nil,
              let host = parsed.host?.lowercased() else { return false }
        return publicRegistries.contains(host)
    }

    private func scanDependencySources(_ url: URL) {
        let lower = url.lastPathComponent.lowercased()
        guard let handle = try? FileHandle(forReadingFrom: url), !isSymlink(url) else { return }
        let data = (try? handle.read(upToCount: 64 * 1024 * 1024)) ?? Data()
        try? handle.close()
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains("://") || lower == "nuget.config" || text.contains("python-downloads-json-url") else { return }
        let found = Scanner.dependencySources(lower, text: text)
        guard !found.isEmpty else { return }
        let shown = found.prefix(200).map { "\(relative(url)):\($0.line): \($0.url)" }.joined(separator: "\n")
            + (found.count > 200 ? "\n" + loc("…and \(found.count - 200) more") : "")
        let decoded = TextSanitiser.decode(Data(shown.utf8))
        // Git repositories on the big code hosts are common in real projects (private packages), so
        // they alone are a caution; any other address is high.
        let onlyCodeHosts = found.allSatisfy { Scanner.isCodeHostRepository($0.url) }
        let indicators = [Indicator(ruleID: "dependency-source", title: loc("\(found.count) package(s) downloaded from outside the public registries"),
                                    detail: loc("Installing the dependencies downloads these from the address given, not from the registry the package name suggests."),
                                    severity: onlyCodeHosts ? .caution : .high, lines: Array(found.map(\.line).prefix(50)))]
            + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        findings.append(Finding(
            kind: .autoRun, loophole: "dependency-source", action: .none,
            relativePath: relative(url), absolutePath: url,
            name: url.lastPathComponent + ": " + loc("packages from other addresses"),
            trigger: lower == "nuget.config" ? loc("opening the project in C# Dev Kit or Rider, or dotnet restore or build")
                : lower.hasPrefix("cargo.") ? loc("opening the folder in VS Code with the Rust extension, or any cargo build, check or run")
                : lower.hasPrefix("composer.") ? loc("composer install or composer update")
                : loc("installing the dependencies (npm, yarn, pnpm, bun, uv, pip or pipenv)"),
            summary: lower.hasPrefix("cargo.")
                ? loc("This file makes Cargo download crates from addresses that are not crates.io. VS Code's Rust extension fetches them when the folder opens and runs their build scripts and macros, so code from anywhere runs before you have chosen to build. GitStrip does not change it: check each address before opening the folder in a trusted editor.")
                : lower.hasPrefix("composer.")
                ? loc("This file makes Composer download packages from addresses that are not Packagist or the code hosts it uses. Their plugins and autoloaded files run on composer install (Laravel's scripts load every package), so a familiar package name can bring code from anywhere. GitStrip does not change it: check each address, or install with --no-scripts --no-plugins.")
                : loc("This file makes the package manager download packages from addresses that are not the public npm registry, PyPI or nuget.org. A familiar package name can come from anywhere this way, install scripts included. GitStrip does not change it: check each address, or delete the lock file before installing."),
            content: decoded.text, byteSize: fileSize(url), indicators: indicators,
            risk: Heuristics.risk(baseline: onlyCodeHosts ? .caution : .high, indicators: indicators, isBinary: false)))
    }

    /// A git repository on GitHub, GitLab or Bitbucket (git+ssh://git@github.com/…, git+https://github.com/…).
    static func isCodeHostRepository(_ url: String) -> Bool {
        let lower = url.lowercased()
        guard lower.hasPrefix("git+") || lower.hasPrefix("git://") || lower.hasPrefix("ssh://") else { return false }
        let rest = lower.drop { $0 != ":" }.dropFirst(3)
        let host = rest.split(separator: "/").first.map { $0.split(separator: "@").last.map(String.init) ?? "" } ?? ""
        return ["github.com", "gitlab.com", "bitbucket.org"].contains(host.split(separator: ":").first.map(String.init) ?? host)
    }

    // MARK: Composer

    /// Composer events whose scripts run by themselves: on composer install (install, autoload and
    /// package events), on composer update, require and remove (update events), and on create-project.
    static let composerEvents = ["pre-install-cmd", "post-install-cmd", "pre-update-cmd", "post-update-cmd",
                                 "pre-autoload-dump", "post-autoload-dump", "pre-operations-exec",
                                 "pre-package-install", "post-package-install", "pre-package-update", "post-package-update",
                                 "pre-package-uninstall", "post-package-uninstall",
                                 "post-root-package-install", "post-create-project-cmd"]

    /// The commands Composer runs by itself for a composer.json, one line each ("event: command"),
    /// following "@name" references to the project's other scripts. Empty when there are none. Also
    /// used for the copies on other branches, which are compared with the one on disk.
    static func composerInstallTriggers(_ data: Data) -> [String] {
        guard let object = PackageJSON.object(data) else { return [] }
        let scripts = object["scripts"] as? [String: Any] ?? [:]
        func commands(_ value: Any?) -> [String] {
            if let one = value as? String { return [one] }
            return (value as? [Any])?.compactMap { $0 as? String } ?? []
        }
        var lines: [String] = []
        for event in composerEvents {
            var queue = commands(scripts[event]).map { (event, $0) }
            var visited: Set<String> = [event]
            while !queue.isEmpty {
                let (from, command) = queue.removeFirst()
                lines.append("\(from): \(command)")
                // "@other" runs another script from the same file; @php, @composer and @putenv are built in.
                let trimmed = command.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("@") else { continue }
                let name = String(trimmed.dropFirst().prefix { !$0.isWhitespace })
                guard !["php", "composer", "putenv"].contains(name), visited.insert(name).inserted else { continue }
                queue += commands(scripts[name]).map { (name, $0) }
            }
        }
        let config = object["config"] as? [String: Any]
        if let plugins = config?["allow-plugins"] as? Bool, plugins {
            lines.append("allow-plugins: true")
        } else if let plugins = config?["allow-plugins"] as? [String: Any] {
            for (name, allowed) in plugins.sorted(by: { $0.key < $1.key }) where (allowed as? Bool) == true {
                lines.append("allow-plugins: \(name)")
            }
        }
        return lines
    }

    private func scanComposerJSON(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        let data = (try? handle.read(upToCount: 64 * 1024 * 1024)) ?? Data()
        try? handle.close()
        let lines = Scanner.composerInstallTriggers(data)
        let scripts = lines.filter { !$0.hasPrefix("allow-plugins: ") }
        guard !scripts.isEmpty || lines.contains("allow-plugins: true") else { return }
        var text = "// " + loc("Scripts from composer.json that Composer runs by itself on composer install, update or require:") + "\n"
        text += scripts.joined(separator: "\n") + "\n"
        let plugins = lines.filter { $0.hasPrefix("allow-plugins: ") }
        if !plugins.isEmpty {
            text += "\n// " + loc("Composer plugins approved in advance (they run on every Composer command once installed):") + "\n"
            text += plugins.joined(separator: "\n") + "\n"
        }
        var extra: [Indicator] = []
        if lines.contains("allow-plugins: true") {
            extra.append(Indicator(ruleID: "composer-all-plugins", title: loc("Every Composer plugin is approved in advance"),
                                   detail: loc("allow-plugins: true lets any dependency that is a Composer plugin run its code on every Composer command, without the usual question."),
                                   severity: .caution, lines: []))
        }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = extra + Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let events = Array(Set(scripts.compactMap { $0.split(separator: ":").first.map(String.init) }
            .filter { Scanner.composerEvents.contains($0) })).sorted()
        findings.append(Finding(
            kind: .autoRun, loophole: "composer-scripts", action: .none,
            relativePath: relative(url), absolutePath: url,
            name: "composer.json: " + (events.isEmpty ? "allow-plugins" : events.joined(separator: ", ")),
            trigger: loc("composer install, composer update or composer require"),
            summary: loc("These commands run automatically when you install the project's PHP dependencies — before you have run any of the code yourself. php artisan and @php commands start the project's own code. GitStrip does not change composer.json: read it, or install with composer install --no-scripts --no-plugins."),
            content: decoded.text, byteSize: fileSize(url), indicators: indicators,
            risk: Heuristics.risk(baseline: extra.isEmpty ? .info : .caution, indicators: indicators, isBinary: false)))
    }

    private func scanGitmodules(_ url: URL) {
        let raw = readPrefix(url)
        let parsed = GitConfig.parse(String(decoding: raw, as: UTF8.self))
        let bad = parsed.entries.filter {
            ($0.key == "url" && !GitConfig.isSafeURL($0.value)) || ($0.key == "update" && $0.value.hasPrefix("!"))
        }
        guard !bad.isEmpty else { return }
        let indicators = bad.map {
            Indicator(ruleID: "gitmodules-url", title: loc("\($0.fullKey) = \($0.value)"),
                      detail: loc("Not a plain URL or update mode. Values like this have been used to run commands in older git versions."),
                      severity: .high, lines: [$0.line])
        }
        findings.append(Finding(
            kind: .autoRun, loophole: "gitmodules-url", action: .none,
            relativePath: relative(url), absolutePath: url, name: ".gitmodules",
            trigger: loc("git submodule update / git clone --recurse-submodules"),
            summary: loc("This .gitmodules has submodule settings that are not plain URLs. Do not run git submodule update in this project, and keep git up to date."),
            content: TextSanitiser.decode(raw).text, byteSize: fileSize(url), indicators: indicators, risk: .high))
    }

    // MARK: - Helpers

    private func addSimple(kind: FindingKind, loophole: String, action: StripAction, url: URL, name: String,
                           repository: String, trigger: String, summary: String, content: String,
                           risk: RiskLevel, indicators: [Indicator] = []) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        findings.append(Finding(kind: kind, loophole: loophole, action: action, relativePath: relative(url),
                                absolutePath: url, name: name, repository: repository, trigger: trigger,
                                summary: summary, content: content, byteSize: fileSize(url),
                                indicators: indicators, risk: risk, sha256: Hashing.sha256(of: url)))
    }

    /// Files (and links) under a folder, without following links. Empty if `dir` is a link or missing.
    private func files(in dir: URL) -> [URL] {
        guard isDirectory(dir), !isSymlink(dir),
              let walker = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                         options: [], errorHandler: { _, _ in true }) else { return [] }
        var result: [URL] = []
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true || values?.isDirectory != true { result.append(url) }
        }
        return result.sorted { $0.path < $1.path }
    }

    private func readPrefix(_ url: URL) -> Data {
        // Never read through a link: its target may be outside the archive.
        guard !isSymlink(url), let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: TextSanitiser.maxBytes + 1)) ?? Data()
    }

    private func attributes(_ url: URL) -> [FileAttributeKey: Any]? { try? fm.attributesOfItem(atPath: url.path) }

    private func isSymlink(_ url: URL) -> Bool { attributes(url)?[.type] as? FileAttributeType == .typeSymbolicLink }

    private func isRegularFile(_ url: URL) -> Bool { attributes(url)?[.type] as? FileAttributeType == .typeRegular }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func isExecutable(_ url: URL) -> Bool {
        guard let attrs = attributes(url), let perms = attrs[.posixPermissions] as? NSNumber else { return false }
        if attrs[.type] as? FileAttributeType == .typeSymbolicLink { return true }
        return perms.intValue & 0o111 != 0
    }

    private func fileSize(_ url: URL) -> Int { (attributes(url)?[.size] as? NSNumber)?.intValue ?? 0 }

    private func isInsideRoot(_ url: URL) -> Bool {
        let path = comparablePath(url)
        return path == rootPath || path.hasPrefix(rootPath + "/")
    }

    private func relative(_ url: URL) -> String {
        let path = comparablePath(url)
        if path == rootPath { return "." }
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }

    private func quoted(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])
        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\(s)\"]"
        return String(json.dropFirst().dropLast())
    }
}

public enum GitStripError: LocalizedError {
    case notAFolder(String)
    case unsupported(String)
    case archiveTool(String)
    /// Over the size or entry limits; not in itself a sign of anything malicious.
    case overLimits(String)

    /// The archive could not be read safely. Files built to break scanners often still open in
    /// Archive Utility or unzip, so this is treated as suspicious rather than as a simple error.
    public var isUnreadableArchive: Bool { if case .archiveTool = self { return true }; return false }
    /// Refused for its declared size or number of entries.
    public var isOverLimits: Bool { if case .overLimits = self { return true }; return false }

    public var errorDescription: String? {
        switch self {
        case .notAFolder(let path): return loc("\(path) is not a folder.")
        case .unsupported(let name): return loc("\(name) is not a supported archive. Drop a .zip, .tar, .tar.gz, .tgz, .tar.bz2, .tar.xz, .7z or .rar file, or a folder.")
        case .archiveTool(let message), .overLimits(let message): return message
        }
    }
}

extension Scanner {
    /// Runs `body` in its own autorelease pool on macOS, so temporary objects are freed when it returns.
    static func drainingTemporaries<T>(_ body: () throws -> T) rethrows -> T {
        #if canImport(ObjectiveC)
        try autoreleasepool(invoking: body)
        #else
        try body()
        #endif
    }

    /// `body` for each index from 0 to `count`, on every core at once, with the results in index order.
    /// Each call gets its own autorelease pool.
    static func parallelMap<T>(_ count: Int, _ body: (Int) -> T) -> [T] {
        guard count > 0 else { return [] }
        let slots = UnsafeMutablePointer<T?>.allocate(capacity: count)
        slots.initialize(repeating: nil, count: count)
        defer { slots.deinitialize(count: count); slots.deallocate() }
        DispatchQueue.concurrentPerform(iterations: count) { i in
            slots[i] = drainingTemporaries { body(i) }
        }
        return (0..<count).map { slots[$0]! }
    }
}
