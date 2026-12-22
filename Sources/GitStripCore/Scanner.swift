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
        var gitmodules: [URL] = []
        var gitLinkFiles: [URL] = []
        var toolItems: [(URL, ToolRule)] = []
        var bundles: [URL] = []
        var contentFiles: [URL] = []
        var skippedDirs: [URL] = []
        var fileCount = 0

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                         errorHandler: { _, _ in true }) else {
            throw GitStripError.notAFolder(root.path)
        }

        // FileManager's enumerator never follows symbolic links into other folders.
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let insideGit = isInsideGitDirectory(url)
            let inNodeModules = url.deletingLastPathComponent().pathComponents.contains("node_modules")

            if values?.isSymbolicLink == true {
                fileCount += 1
                if lower == ".git" { addGitFolderSymlink(url) } else if !insideGit { checkProjectSymlink(url) }
                continue
            }

            if !insideGit, let reason = Scanner.deceptiveName(name) {
                addDeceptiveName(url, reason: reason)
                if values?.isDirectory == true { walker.skipDescendants(); skippedDirs.append(url) }
                continue
            }
            if !insideGit && (lower == "__macosx" || (name.hasPrefix("._") && values?.isDirectory != true)) {
                addMetadata(url)
                if values?.isDirectory == true { walker.skipDescendants(); skippedDirs.append(url) }
                continue
            }

            if values?.isDirectory == true {
                if isGitDirectory(url) { gitDirs.append(url); continue }
                if insideGit || inNodeModules { continue }
                if Scanner.projectHookFolders.contains(lower) { projectHookDirs.append(url) }
                if let rule = ToolRule.match(name: name, isDirectory: true) {
                    toolItems.append((url, rule))
                    if rule.loophole != "node-modules" { walker.skipDescendants(); skippedDirs.append(url) }
                } else if ["app", "scptd", "workflow", "mpkg", "pkg"].contains(url.pathExtension.lowercased()) {
                    bundles.append(url)
                    walker.skipDescendants()
                    skippedDirs.append(url)
                }
                continue
            }

            fileCount += 1
            if lower == ".git" || (lower == "commondir" && isGitDirectory(url.deletingLastPathComponent())) {
                gitLinkFiles.append(url)
            }
            if insideGit || inNodeModules { continue }
            if name == "package.json" { packageFiles.append(url) }
            if name == ".gitmodules" { gitmodules.append(url) }
            if let rule = ToolRule.match(name: name, isDirectory: false) {
                toolItems.append((url, rule))
            } else {
                contentFiles.append(url)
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
            guard let target = pointedGitDirectory(pointer), !gitDirs.contains(where: { comparablePath($0) == comparablePath(target) }) else { continue }
            gitDirs.append(target)
            queue.append(target.appendingPathComponent("commondir"))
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
        var sourcesChecked = 0
        for file in contentFiles where !seenPaths.contains(comparablePath(file)) {
            let verdict = ContentInspector.inspect(file, size: fileSize(file), isExecutable: isExecutable(file))
            if !verdict.hits.isEmpty {
                addContentFinding(file, hits: verdict.hits)
            } else if verdict.treatAsSource, sourcesChecked < Scanner.maxSourceFiles {
                sourcesChecked += 1
                scanSource(file)
            }
        }
        for file in packageFiles { scanPackageJSON(file) }
        for file in gitmodules { scanGitmodules(file) }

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
            || gitDirs.contains { path.hasPrefix(comparablePath($0) + "/") }
    }

    /// A `.git` folder (any case: the Mac's file system ignores case, and so does git on it),
    /// a bare repository, or a submodule's git folder under `.git/modules/`.
    /// Lenient on purpose: git accepts a HEAD that is a symbolic link, `objects` or `refs` that are links,
    /// and worktree folders that hold only HEAD and `commondir`. Treating one extra folder as a git
    /// folder only means its hooks are emptied; missing one means its hooks survive.
    private func isGitDirectory(_ url: URL) -> Bool {
        if url.lastPathComponent.lowercased() == ".git" { return true }
        let head = url.appendingPathComponent("HEAD")
        guard exists(head), looksLikeGitHEAD(head) else { return false }
        return ["objects", "refs", "commondir"].contains { exists(url.appendingPathComponent($0)) }
    }

    /// What git itself accepts as HEAD: "ref: refs/…", a bare object id, or a link into refs/.
    /// Rejects reflogs (.git/logs/HEAD), which sit next to a logs/refs folder.
    private func looksLikeGitHEAD(_ head: URL) -> Bool {
        if let target = try? fm.destinationOfSymbolicLink(atPath: head.path) { return target.hasPrefix("refs/") }
        guard let handle = try? FileHandle(forReadingFrom: head) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 512)) ?? Data()
        let line = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("ref:") { return true }
        return (text.count == 40 || text.count == 64) && text.allSatisfy(\.isHexDigit)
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
                      repository: repo, trigger: "any git command that reads history",
                      summary: "Makes git read objects from another folder, so the history you see may not be what is in the archive. Stripping deletes it.",
                      content: TextSanitiser.decode(readPrefix(file)).text, risk: .caution)
        }
    }

    // MARK: - Hook files

    private func addHookFinding(kind: FindingKind, loophole: String, url: URL, repository: String, baseline: RiskLevel) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }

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
                unreadableReason = "[This hook is a link to \(target), which is outside the project, so it cannot be inspected. A hook that points outside the project should not be trusted.]"
            }
        } else {
            data = readPrefix(url)
        }

        let decoded = TextSanitiser.decode(data)
        let content = unreadableReason ?? decoded.text
        var indicators = Heuristics.analyse(content, hiddenCharacterLines: decoded.hiddenCharacterLines)
        if let target = symlinkTarget {
            indicators.insert(Indicator(ruleID: "symlink", title: "This hook is a symbolic link to \(target)",
                                        detail: "The code lives somewhere else, where it is easy to overlook.",
                                        severity: .high, lines: []), at: 0)
        }

        let summary: String
        let trigger: String
        switch kind {
        case .projectHook:
            trigger = "once core.hooksPath points at this folder (husky or an install script does this) — then on " + (hookTrigger ?? "git commands")
            summary = "A hook kept in a project folder rather than in .git/hooks. Git ignores it until something sets core.hooksPath to this folder — husky does that on npm install, and a malicious install script can do the same. Husky itself is a real, popular tool: check that this only runs linters or tests."
        case .customHooksPathHook:
            trigger = hookTrigger ?? "when called by another hook"
            summary = "This file is in a folder that this repository's git config points hooks at (core.hooksPath), so git runs it instead of the normal hooks folder. Redirecting hooks hides them from anyone who only checks .git/hooks."
        default:
            if known {
                trigger = hookTrigger!
                summary = "An active git hook. Git runs it automatically, with your full user permissions, without asking. Git never copies hooks when you clone, so a hook that arrives inside a download was put there on purpose by whoever made the archive."
            } else {
                trigger = "not run by git directly — probably called by another hook"
                summary = "Not a standard hook name. Files like this are usually helper scripts or payloads that another hook runs. Git itself ignores it, but nothing legitimate needs it in the hooks folder."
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
            text += "Git would run these files from \(relative(resolved)):\n"
            for file in targetFiles {
                text += "\n───── \(relative(file)) ─────\n" + TextSanitiser.decode(readPrefix(file)).text + "\n"
            }
            if targetFiles.isEmpty { text += "(the folder is empty today — anything put there later would run)\n" }
        } else {
            text += "The link points outside the project, so its contents cannot be inspected.\n"
        }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        var indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        indicators.insert(Indicator(ruleID: "hooks-symlink", title: "The hooks folder is a link to \(target)",
                                    detail: "Git follows the link and runs whatever is in that folder, while .git/hooks looks empty.",
                                    severity: .critical, lines: [1]), at: 0)
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-hooks-symlink", action: .replaceWithEmptyFolder,
            relativePath: relative(link), absolutePath: link, name: "hooks (link)", repository: repository,
            trigger: "every git command that runs hooks — commit, checkout, merge, push and more",
            summary: "This repository's hooks folder is a symbolic link to another folder, so git runs the files there as hooks. Stripping deletes the link and puts an empty, real hooks folder in its place.",
            content: decoded.text, symlinkTarget: target, indicators: indicators, risk: .critical))
    }

    private func addGitSymlink(_ link: URL, repository: String) {
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let (target, _, inside) = describeLinkTarget(link)
        let isConfig = link.lastPathComponent == "config"
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-symlink", action: .delete,
            relativePath: relative(link), absolutePath: link, name: link.lastPathComponent + " (link)", repository: repository,
            trigger: "any git command in this repository",
            summary: "Git does not create symbolic links inside its own folder. This one points to \(target)\(inside ? "" : ", outside the archive"). Stripping deletes it\(isConfig ? "; a safe config is re-created in its place" : "").",
            content: "\(link.lastPathComponent) → \(target)", symlinkTarget: target,
            indicators: [Indicator(ruleID: "git-symlink", title: "Symbolic link inside a git folder",
                                   detail: "Can make git read settings or files from somewhere else.", severity: .high, lines: [1])],
            risk: isConfig ? .critical : .high))
    }

    private func addGitFolderSymlink(_ link: URL) {
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let (target, _, inside) = describeLinkTarget(link)
        findings.append(Finding(
            kind: .gitSymlink, loophole: "git-folder-symlink", action: .delete,
            relativePath: relative(link), absolutePath: link, name: ".git (link)",
            trigger: "any git command run in this folder",
            summary: "This project's .git is a link to \(target)\(inside ? "" : ", outside the archive"). Git would use that folder's hooks and config. Stripping deletes the link.",
            content: ".git → \(target)", symlinkTarget: target,
            indicators: [Indicator(ruleID: "git-folder-symlink", title: ".git is a symbolic link",
                                   detail: "Git uses whatever git folder the link points at.", severity: .high, lines: [1])],
            risk: .high))
    }

    /// The folder a `commondir` or `.git` (gitdir:) file names, if it is a real folder inside the project.
    private func pointedGitDirectory(_ file: URL) -> URL? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: file.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        var target = TextSanitiser.decode(readPrefix(file)).text.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if file.lastPathComponent.lowercased() == ".git" {
            guard target.lowercased().hasPrefix("gitdir:") else { return nil }
            target = String(target.dropFirst("gitdir:".count)).trimmingCharacters(in: .whitespaces)
        }
        guard !target.isEmpty, !target.hasPrefix("~"), !target.contains("$") else { return nil }
        let resolved = URL(fileURLWithPath: target, relativeTo: file.deletingLastPathComponent()).standardizedFileURL.resolvingSymlinksInPath()
        guard isInsideRoot(resolved), fm.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return resolved
    }

    /// A `.git` file (`gitdir: …`) or a `commondir` file pointing outside the archive.
    private func scanGitLink(_ url: URL) {
        let decoded = TextSanitiser.decode(readPrefix(url))
        var target = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.lastPathComponent.lowercased() == ".git" {
            guard target.lowercased().hasPrefix("gitdir:") else { return }
            target = String(target.dropFirst("gitdir:".count)).trimmingCharacters(in: .whitespaces)
        }
        guard !target.isEmpty else { return }
        let lexical = URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
        // Git follows links while resolving the path; check both the plain and the followed form.
        let followed = lexical.resolvingSymlinksInPath()
        guard target.hasPrefix("~") || target.contains("$") || !isInsideRoot(lexical) || !isInsideRoot(followed) else { return }

        addSimple(kind: .gitLink, loophole: "git-link-outside", action: .delete, url: url,
                  name: url.lastPathComponent.lowercased() == ".git" ? ".git (pointer)" : "commondir",
                  repository: "", trigger: "any git command run in this folder",
                  summary: "This file tells git to use the git folder at \(target), which is outside the archive. Any hooks there would run, and GitStrip cannot check them. Stripping deletes this pointer, so git no longer treats the folder as a repository.",
                  content: decoded.text, risk: .high,
                  indicators: [Indicator(ruleID: "git-link-outside", title: "Uses a git folder outside the archive",
                                         detail: "Git would read settings and hooks from \(target).", severity: .high, lines: [1])])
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
            indicators.append(Indicator(ruleID: "config-formatting", title: "Written in an unusual way that can hide settings",
                                        detail: "Settings on the same line as their [section], values continued with a backslash, a byte-order mark or lines git would reject.",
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
                    indicators.append(Indicator(ruleID: "include-outside", title: "Includes a file GitStrip cannot read: \(entry.value)",
                                                detail: "The include line is dropped by the rebuild.", severity: .high, lines: [entry.line]))
                }
            }
        }

        let isMainConfig = loophole == "git-config"
        if isMainConfig && indicators.isEmpty { return }
        let dropped = parsed.entries.filter { !GitConfig.isSafe($0, context: context) }.count
        let summary: String
        switch loophole {
        case "git-config-worktree":
            summary = "A config.worktree file. Git reads it when extensions.worktreeConfig is on, and it can hold any setting — including hook redirects. Stripping deletes it."
        case "git-config-include":
            summary = "A config file pulled in by include.path. It can contain any setting. Stripping deletes it (the include line is dropped from the main config too)."
        default:
            summary = "This repository's config has \(dropped) setting(s) that are not on GitStrip's safe list. Stripping rewrites the file keeping only the repository format, remotes, branches, submodule URLs and a few core switches — nothing that can run a program."
        }
        findings.append(Finding(
            kind: .gitConfig, loophole: isMainConfig && dropped == 0 ? "git-config-formatting" : loophole,
            action: isMainConfig ? .rebuildConfig : .delete,
            relativePath: relative(file), absolutePath: file,
            name: isMainConfig ? "config (\(dropped) setting\(dropped == 1 ? "" : "s") dropped)" : file.lastPathComponent,
            repository: relative(gitDir),
            trigger: "every git command in this repository reads it",
            summary: summary, content: decoded.text, isTruncated: decoded.isTruncated, byteSize: fileSize(file),
            indicators: indicators.sorted { $0.severity > $1.severity },
            risk: Heuristics.risk(baseline: .info, indicators: indicators, isBinary: false),
            sha256: Hashing.sha256(of: file)))
    }

    /// Scans the folder `core.hooksPath` points at, if it is inside the project.
    private func scanHooksPath(_ value: String, gitDir: URL, line: Int) -> [Indicator] {
        if value.hasPrefix("/") || value.hasPrefix("~") || value.contains("$") {
            return [Indicator(ruleID: "hookspath-outside", title: "Hooks folder is outside the project: \(value)",
                              detail: "GitStrip cannot see what is in it. The setting is dropped by the rebuild.",
                              severity: .high, lines: [line])]
        }
        let base = gitDir.lastPathComponent.lowercased() == ".git" ? gitDir.deletingLastPathComponent() : gitDir
        let dir = base.appendingPathComponent(value).standardizedFileURL
        guard isInsideRoot(dir) else {
            return [Indicator(ruleID: "hookspath-outside", title: "Hooks folder resolves outside the archive: \(value)",
                              detail: "The setting is dropped by the rebuild.", severity: .high, lines: [line])]
        }
        for file in files(in: dir) where !file.lastPathComponent.hasSuffix(".sample") {
            addHookFinding(kind: .customHooksPathHook, loophole: "git-config", url: file, repository: relative(gitDir), baseline: .high)
        }
        return []
    }

    // MARK: - Editors, AI assistants and tools

    private func addToolFinding(_ url: URL, rule: ToolRule) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        let loophole = LoopholeCatalogue.get(rule.loophole)
        var text: String
        var size = 0
        if isDirectory(url) {
            let all = files(in: url)
            size = all.reduce(0) { $0 + fileSize($1) }
            if rule.loophole == "node-modules" {
                let packages = (try? fm.contentsOfDirectory(atPath: url.path))?.filter { !$0.hasPrefix(".") }.sorted() ?? []
                text = "\(all.count) files, \(packages.count) top-level packages:\n" + packages.prefix(400).joined(separator: "\n")
            } else {
                text = "\(all.count) file(s) in \(relative(url)):\n" + all.prefix(200).map { "  " + relative($0) }.joined(separator: "\n") + "\n"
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
            size = fileSize(url)
            text = TextSanitiser.decode(readPrefix(url)).text
        }
        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        findings.append(Finding(
            kind: .toolConfig, loophole: rule.loophole, action: .delete,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent + (isDirectory(url) ? "/" : ""),
            trigger: rule.trigger,
            summary: loophole.risk + " Not needed to review the code. Stripping deletes it from the cleaned copy.",
            content: decoded.text, byteSize: size, indicators: indicators,
            risk: Heuristics.risk(baseline: loophole.severity >= .high ? .caution : .info, indicators: indicators, isBinary: false)))
    }

    // MARK: - Files that hide code

    private func addBundleFinding(_ bundle: URL) {
        guard seenPaths.insert(comparablePath(bundle)).inserted else { return }
        let ext = bundle.pathExtension.lowercased()
        let what = ContentInspector.runnableExtensions[ext] ?? "macOS bundle"
        let all = files(in: bundle)
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "macos-runnable", action: .delete,
            relativePath: relative(bundle), absolutePath: bundle, name: bundle.lastPathComponent,
            trigger: "double-clicking it",
            summary: "A \(what) inside a source project. Double-clicking it runs a program. Not needed to review code; stripping deletes it.",
            content: "\(what) containing \(all.count) file(s):\n" + all.prefix(300).map { "  " + relative($0) }.joined(separator: "\n"),
            byteSize: all.reduce(0) { $0 + fileSize($1) },
            indicators: [Indicator(ruleID: "macos-runnable", title: what, detail: "Runs a program when opened.", severity: .high, lines: [])],
            risk: .high))
    }

    private func addContentFinding(_ url: URL, hits: [ContentInspector.Hit]) {
        guard let primary = hits.max(by: { $0.severity < $1.severity }) else { return }
        let size = fileSize(url)
        seenPaths.insert(comparablePath(url))
        let decoded = TextSanitiser.decode(readPrefix(url))
        var text = hits.map { "• " + $0.title }.joined(separator: "\n") + "\n"
        for hit in hits where !hit.evidence.isEmpty { text += "\n" + hit.evidence + "\n" }
        text += "\n───── File contents (as text) ─────\n" + decoded.text
        let shown = TextSanitiser.decode(Data(text.utf8))
        var indicators = hits.map { Indicator(ruleID: $0.loophole, title: $0.title, detail: $0.detail, severity: $0.severity, lines: []) }
        indicators += Heuristics.analyse(shown.text, hiddenCharacterLines: shown.hiddenCharacterLines).filter { $0.severity >= .high }
        findings.append(Finding(
            kind: .suspiciousFile, loophole: primary.loophole, action: .delete,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: "when project code, a viewer or a double-click opens it",
            summary: LoopholeCatalogue.get(primary.loophole).risk + " Not needed to review code; stripping deletes it from the cleaned copy.",
            content: shown.text, isBinary: decoded.isBinary, isTruncated: decoded.isTruncated, byteSize: size,
            isExecutable: isExecutable(url), indicators: indicators,
            risk: Heuristics.risk(baseline: primary.severity, indicators: indicators, isBinary: false),
            sha256: Hashing.sha256(of: url)))
    }

    private func checkProjectSymlink(_ link: URL) {
        let (target, resolved, inside) = describeLinkTarget(link)
        guard !inside || target.hasPrefix("~") || target.contains("$") else { return }
        guard seenPaths.insert(comparablePath(link)).inserted else { return }
        let secret = Heuristics.analyse(target).contains { $0.ruleID == "credentials" }
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "symlink-outside", action: .delete,
            relativePath: relative(link), absolutePath: link, name: link.lastPathComponent + " (link)",
            trigger: "when the project, a script or an editor opens this file",
            summary: "This file is a link to \(target), outside the project. Opening it reads (or writes) that file instead\(secret ? " — and the target looks like a secret" : ""). Stripping deletes the link.",
            content: "\(relative(link)) → \(target)\nResolves to: \(resolved.path)", symlinkTarget: target,
            indicators: [Indicator(ruleID: "symlink-outside", title: "Link to \(target)", detail: "Points outside the project.",
                                   severity: secret ? .critical : .high, lines: [1])],
            risk: secret ? .critical : .high))
    }

    /// Why a file name is deceptive, or nil.
    static func deceptiveName(_ name: String) -> String? {
        for scalar in name.unicodeScalars {
            let v = scalar.value
            if (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v) || v == 0x061C || v == 0x200E || v == 0x200F {
                return String(format: "contains the direction-changing character U+%04X", v)
            }
            if v < 0x20 || v == 0x7F { return String(format: "contains the control character 0x%02X", v) }
            if (0x200B...0x200D).contains(v) || v == 0xFEFF || v == 0x2060 { return String(format: "contains the invisible character U+%04X", v) }
        }
        if name.contains("          ") { return "contains a long run of spaces that can push the real extension out of view" }
        if name.hasSuffix(" ") || name.hasSuffix(".") && name.count > 1 && name != ".." { return "ends with a space or dot" }
        return nil
    }

    private func addDeceptiveName(_ url: URL, reason: String) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        let visible = TextSanitiser.decode(Data(url.lastPathComponent.utf8)).text
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "deceptive-filename", action: .delete,
            relativePath: TextSanitiser.decode(Data(relative(url).utf8)).text, absolutePath: url, name: visible,
            trigger: "when you open it believing it is something else",
            summary: "This name \(reason). Names like this are used to disguise what a file really is. Stripping deletes it.",
            content: "Name as stored, with hidden characters shown: \(visible)",
            byteSize: fileSize(url),
            indicators: [Indicator(ruleID: "deceptive-filename", title: "Deceptive file name", detail: reason, severity: .high, lines: [1])],
            risk: .high, sha256: isDirectory(url) ? "" : Hashing.sha256(of: url)))
    }

    private func addMetadata(_ url: URL) {
        guard seenPaths.insert(comparablePath(url)).inserted else { return }
        findings.append(Finding(
            kind: .suspiciousFile, loophole: "macos-metadata", action: .delete,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: "never on its own — some tools restore it as hidden file attributes",
            summary: "macOS metadata left by the archiving tool. Not part of the project; stripping deletes it.",
            content: isDirectory(url) ? "Folder of AppleDouble metadata files." : TextSanitiser.decode(readPrefix(url)).text,
            isBinary: !isDirectory(url), byteSize: fileSize(url),
            indicators: [], risk: .info))
    }

    private func scanSource(_ url: URL) {
        let size = fileSize(url)
        guard size > 0, size <= Scanner.maxSourceBytes else { return }
        let decoded = TextSanitiser.decode(readPrefix(url))
        guard !decoded.isBinary else { return }
        var indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        let payloads = ContentInspector.encodedPayloads(decoded.text)
        if !payloads.isEmpty {
            indicators.insert(Indicator(ruleID: "encoded-payload", title: "Encoded data that " + (payloads.first?.what ?? "decodes to code"),
                                        detail: "A long base64 or hex string that turns into code or a program when decoded.",
                                        severity: .critical, lines: payloads.map(\.line)), at: 0)
        }
        guard ContentInspector.sourceRedFlags(indicators) else { return }
        let shown = indicators.filter { $0.severity >= .high }
        seenPaths.insert(comparablePath(url))
        findings.append(Finding(
            kind: .suspiciousSource, loophole: "suspicious-source", action: .none,
            relativePath: relative(url), absolutePath: url, name: url.lastPathComponent,
            trigger: "when you run the project, its tests or its build",
            summary: "This source file contains patterns that are strongly associated with malware (see the flagged lines). It is part of the project, so GitStrip does not change it — but do not run the project until you understand these lines.",
            content: decoded.text, isTruncated: decoded.isTruncated, byteSize: size, isExecutable: isExecutable(url),
            indicators: shown, risk: Heuristics.risk(baseline: .high, indicators: shown, isBinary: false),
            sha256: Hashing.sha256(of: url)))
    }

    // MARK: - Read-only warnings

    private static let lifecycleScripts = ["preinstall", "install", "postinstall", "preprepare", "prepare",
                                           "postprepare", "prepublish", "prepack", "postpack"]

    private func scanPackageJSON(_ url: URL) {
        let data = readPrefix(url)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = object["scripts"] as? [String: Any] else { return }
        let found = Scanner.lifecycleScripts.compactMap { key -> (String, String)? in
            guard let value = scripts[key] as? String else { return nil }
            return (key, value)
        }
        guard !found.isEmpty else { return }

        var text = "// Lifecycle scripts from package.json — npm, yarn and pnpm run these automatically on install.\n"
        for (key, value) in found { text += "\"\(key)\": \(quoted(value))\n" }

        let packageDir = url.deletingLastPathComponent()
        let nodeFile = try! NSRegularExpression(pattern: #"\bnode\s+([^\s;&|]+\.(?:c|m)?js)\b"#)
        for (_, value) in found {
            for match in nodeFile.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
                guard let r = Range(match.range(at: 1), in: value) else { continue }
                let script = packageDir.appendingPathComponent(String(value[r])).standardizedFileURL
                guard isInsideRoot(script), isRegularFile(script) else { continue }
                text += "\n// ───── \(relative(script)) ─────\n" + TextSanitiser.decode(readPrefix(script)).text + "\n"
            }
        }

        let decoded = TextSanitiser.decode(Data(text.utf8))
        let indicators = Heuristics.analyse(decoded.text, hiddenCharacterLines: decoded.hiddenCharacterLines)
        findings.append(Finding(
            kind: .autoRun, loophole: "npm-lifecycle", action: .none,
            relativePath: relative(url), absolutePath: url,
            name: "package.json: " + found.map(\.0).joined(separator: ", "),
            trigger: "npm install, yarn or pnpm install",
            summary: "These scripts run automatically when you install the project's dependencies — before you have run any of the code yourself. Fake-interview projects often hide malware here or in a file these scripts load. GitStrip does not change package.json: read it, or install with npm install --ignore-scripts.",
            content: decoded.text, byteSize: fileSize(url), indicators: indicators,
            risk: Heuristics.risk(baseline: .info, indicators: indicators, isBinary: false)))
    }

    private func scanGitmodules(_ url: URL) {
        let raw = readPrefix(url)
        let parsed = GitConfig.parse(String(decoding: raw, as: UTF8.self))
        let bad = parsed.entries.filter {
            ($0.key == "url" && !GitConfig.isSafeURL($0.value)) || ($0.key == "update" && $0.value.hasPrefix("!"))
        }
        guard !bad.isEmpty else { return }
        let indicators = bad.map {
            Indicator(ruleID: "gitmodules-url", title: "\($0.fullKey) = \($0.value)",
                      detail: "Not a plain URL or update mode. Values like this have been used to run commands in older git versions.",
                      severity: .high, lines: [$0.line])
        }
        findings.append(Finding(
            kind: .autoRun, loophole: "gitmodules-url", action: .none,
            relativePath: relative(url), absolutePath: url, name: ".gitmodules",
            trigger: "git submodule update / git clone --recurse-submodules",
            summary: "This .gitmodules has submodule settings that are not plain URLs. Do not run git submodule update in this project, and keep git up to date.",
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

    public var errorDescription: String? {
        switch self {
        case .notAFolder(let path): return "\(path) is not a folder."
        case .unsupported(let name): return "\(name) is not a supported archive. Drop a .zip, .tar, .tar.gz, .tgz, .tar.bz2, .tar.xz, .7z or .rar file, or a folder."
        case .archiveTool(let message), .overLimits(let message): return message
        }
    }
}
