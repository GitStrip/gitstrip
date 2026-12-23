import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks a project from a link without cloning it. Scammers often send a GitHub, GitLab or
/// Bitbucket link instead of a zip, and opening a clone in VS Code or Cursor can run its tasks
/// before anyone looks. GitStrip downloads the host's own snapshot archive of one branch (which has
/// no .git folder, so no hooks), or the file a direct link points to, into a private folder, and
/// scans that like any other archive. Nothing is cloned and git is never run.
public enum RemoteFetch {
    public enum Host: String, Sendable { case github, gitlab, bitbucket, direct }

    public struct Target: Sendable, Equatable {
        public let host: Host
        /// The link as the person gave it.
        public let original: URL
        /// What GitStrip downloads.
        public let download: URL
        /// The branch, tag or commit, for repository links ("default branch" when none was given).
        public let ref: String?
        public let suggestedName: String
    }

    public enum Failure: LocalizedError {
        case notALink, unsupported(String), http(Int), tooLarge(Int64), notAnArchive(String)

        public var errorDescription: String? {
            switch self {
            case .notALink: return loc("That does not look like a web link. Paste the full address, starting with https://.")
            case .unsupported(let why): return why
            case .http(let code):
                return code == 404 ? loc("The server says there is nothing at that address (404). The repository may be private, deleted, or the branch name may be wrong.")
                                   : loc("The download failed (HTTP \(code)).")
            case .tooLarge(let bytes): return loc("The download is larger than GitStrip's limit (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))).")
            case .notAnArchive(let type): return loc("The link did not lead to an archive GitStrip can check (the server sent \(type)). If it is a cloud-drive page, download the file in your browser and drop it on GitStrip without opening it.")
            }
        }
    }

    /// Works out what to download. `ref` is an optional branch, tag or commit for repository links.
    public static func target(for text: String, ref explicitRef: String? = nil) throws -> Target {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // git@github.com:owner/repo.git → https://github.com/owner/repo
        var normalised = trimmed
        if let match = trimmed.range(of: #"^git@([^:]+):(.+)$"#, options: .regularExpression), match.lowerBound == trimmed.startIndex {
            let parts = trimmed.dropFirst(4).split(separator: ":", maxSplits: 1)
            normalised = "https://\(parts[0])/\(parts[1])"
        }
        if !normalised.contains("://") { normalised = "https://" + normalised }
        guard let url = URL(string: normalised), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw Failure.notALink
        }
        guard scheme == "https" || scheme == "http" else { throw Failure.unsupported(loc("Only http and https links can be checked.")) }
        let given = explicitRef?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        var parts = url.path.split(separator: "/").map(String.init)

        func repo(_ name: String) -> String { name.hasSuffix(".git") ? String(name.dropLast(4)) : name }
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))) ?? s }

        switch host {
        case "github.com", "www.github.com":
            guard parts.count >= 2 else { throw Failure.unsupported(loc("That GitHub link does not name a repository (it should look like github.com/owner/project).")) }
            let owner = parts[0], name = repo(parts[1])
            var ref = given
            if ref == nil, parts.count >= 4, ["tree", "commit", "blob"].contains(parts[2]) { ref = parts[3...].joined(separator: "/") }
            let download = URL(string: "https://codeload.github.com/\(enc(owner))/\(enc(name))/zip/\(enc(ref ?? "HEAD"))")!
            return Target(host: .github, original: url, download: download, ref: ref, suggestedName: "\(name)-\(ref ?? "default").zip".sanitisedFileName)
        case "gitlab.com", "www.gitlab.com":
            if let dash = parts.firstIndex(of: "-") { parts = Array(parts[..<dash]) + Array(parts[(dash + 1)...]) }
            guard parts.count >= 2 else { throw Failure.unsupported(loc("That GitLab link does not name a project.")) }
            var ref = given
            var projectParts = parts
            if let t = parts.firstIndex(where: { $0 == "tree" || $0 == "commit" || $0 == "blob" }), t >= 2 {
                projectParts = Array(parts[..<t])
                if ref == nil, t + 1 < parts.count { ref = parts[(t + 1)...].joined(separator: "/") }
            }
            let name = repo(projectParts.last!)
            let path = (projectParts.dropLast() + [name]).map(enc).joined(separator: "/")
            let r = ref ?? "HEAD"
            let download = URL(string: "https://gitlab.com/\(path)/-/archive/\(enc(r))/\(enc(name))-\(enc(r.replacingOccurrences(of: "/", with: "-"))).zip")!
            return Target(host: .gitlab, original: url, download: download, ref: ref, suggestedName: "\(name)-\(ref ?? "default").zip".sanitisedFileName)
        case "bitbucket.org", "www.bitbucket.org":
            guard parts.count >= 2 else { throw Failure.unsupported(loc("That Bitbucket link does not name a repository.")) }
            let owner = parts[0], name = repo(parts[1])
            var ref = given
            if ref == nil, parts.count >= 4, ["src", "branch", "commits"].contains(parts[2]) { ref = parts[3] }
            let download = URL(string: "https://bitbucket.org/\(enc(owner))/\(enc(name))/get/\(enc(ref ?? "HEAD")).zip")!
            return Target(host: .bitbucket, original: url, download: download, ref: ref, suggestedName: "\(name)-\(ref ?? "default").zip".sanitisedFileName)
        default:
            let name = url.lastPathComponent.isEmpty || url.lastPathComponent == "/" ? "download" : url.lastPathComponent
            return Target(host: .direct, original: url, download: url, ref: nil, suggestedName: name.sanitisedFileName)
        }
    }

    /// Downloads `target` into a new private folder and returns the file. Refuses anything larger than
    /// `byteLimit` and anything that is not an archive.
    public static func download(_ target: Target, byteLimit: Int64 = Workspace.maxDeclaredBytes) async throws -> URL {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("GitStrip-fetch-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        #if canImport(FoundationNetworking)
        // Linux: URLSession's streaming API is not available there, so curl does the download.
        let file = folder.appendingPathComponent(target.suggestedName)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-fsSL", "--proto", "=https,http", "--max-filesize", "\(byteLimit)", "-A", "GitStrip/\(GitStripInfo.version)",
                       "-w", "%{http_code}", "-o", file.path, target.download.absoluteString]
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        let code = Int(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)) ?? 0
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw p.terminationStatus == 63 ? Failure.tooLarge(byteLimit) : Failure.http(code) }
        let contentType = loc("an unknown type")
        #else
        var request = URLRequest(url: target.download, timeoutInterval: 60)
        // A generic client name: nothing about the person is sent.
        request.setValue("GitStrip/\(GitStripInfo.version)", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.http(0) }
        guard (200..<300).contains(http.statusCode) else { throw Failure.http(http.statusCode) }
        if http.expectedContentLength > byteLimit { throw Failure.tooLarge(http.expectedContentLength) }

        var name = target.suggestedName
        if target.host == .direct, let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           let range = disposition.range(of: #"filename\*?=(?:UTF-8'')?"?([^";]+)"?"#, options: .regularExpression) {
            let raw = String(disposition[range]).replacingOccurrences(of: #"^filename\*?=(?:UTF-8'')?"?"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            name = (raw.removingPercentEncoding ?? raw).sanitisedFileName
        }
        let file = folder.appendingPathComponent(name)
        guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: file) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? handle.close() }
        var written: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(1 << 20)
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 20 {
                written += Int64(buffer.count)
                if written > byteLimit { throw Failure.tooLarge(written) }
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        try handle.write(contentsOf: buffer)
        try handle.close()
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? loc("an unknown type")
        #endif

        // Name the file after what it is, so the archive tool and the evidence record agree.
        var final = file
        if !ArchiveTool.isArchive(file) {
            guard ArchiveTool.looksLikeArchive(file) else {
                throw Failure.notAnArchive(contentType)
            }
            final = file.appendingPathExtension(ArchiveTool.isZip(file) ? "zip" : "tar.gz")
            try fm.moveItem(at: file, to: final)
        }
        Workspace.markQuarantined(final, from: nil)
        return final
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }

    /// A safe single file name: no folders, no leading dots, no control characters.
    var sanitisedFileName: String {
        var s = String(unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while s.hasPrefix(".") { s.removeFirst() }
        if s.isEmpty { s = "download" }
        return String(s.prefix(120))
    }
}

// MARK: - Other branches

extension RemoteFetch {
    /// A repository's branches, as its host lists them.
    public struct Branches: Sendable, Equatable {
        public let defaultBranch: String?
        public let names: [String]
        /// False when the host has more branches than GitStrip lists (`maxBranchPages` pages), or a later
        /// page could not be read: `names` is then only the start of the list.
        public var complete: Bool = true
    }

    /// Branches per API page (the most each host allows) and how many pages are read at most.
    /// GitHub allows 60 unauthenticated API requests an hour, so the list stops at 1,000 branches.
    static let branchPageSize = 100
    static let maxBranchPages = 10

    /// The API addresses for a repository link: its details (for the default branch) and its branches.
    static func branchAPI(for target: Target) -> (repository: URL, branches: URL)? {
        let parts = target.original.path.split(separator: "/").map(String.init)
        func repo(_ name: String) -> String { name.hasSuffix(".git") ? String(name.dropLast(4)) : name }
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s }
        switch target.host {
        case .github:
            guard parts.count >= 2 else { return nil }
            let base = "https://api.github.com/repos/\(enc(parts[0]))/\(enc(repo(parts[1])))"
            return (URL(string: base)!, URL(string: base + "/branches?per_page=100")!)
        case .gitlab:
            var project = parts
            if let dash = project.firstIndex(of: "-") { project = Array(project[..<dash]) }
            if let t = project.firstIndex(where: { ["tree", "commit", "blob"].contains($0) }), t >= 2 { project = Array(project[..<t]) }
            guard project.count >= 2 else { return nil }
            project[project.count - 1] = repo(project[project.count - 1])
            let base = "https://gitlab.com/api/v4/projects/\(enc(project.joined(separator: "/")))"
            return (URL(string: base)!, URL(string: base + "/repository/branches?per_page=100")!)
        case .bitbucket:
            guard parts.count >= 2 else { return nil }
            let base = "https://api.bitbucket.org/2.0/repositories/\(enc(parts[0]))/\(enc(repo(parts[1])))"
            return (URL(string: base)!, URL(string: base + "/refs/branches?pagelen=100")!)
        case .direct:
            return nil
        }
    }

    /// Reads the two API answers. Kept separate from the network so it can be tested.
    static func parseBranches(host: Host, repository: Data, branches: Data) -> Branches {
        Branches(defaultBranch: parseDefaultBranch(host: host, repository: repository),
                 names: parseBranchPage(host: host, data: branches).names)
    }

    static func parseDefaultBranch(host: Host, repository: Data) -> String? {
        let repo = (try? JSONSerialization.jsonObject(with: repository)) as? [String: Any]
        switch host {
        case .github, .gitlab: return repo?["default_branch"] as? String
        case .bitbucket: return (repo?["mainbranch"] as? [String: Any])?["name"] as? String
        case .direct: return nil
        }
    }

    /// One page of a branch list, and whether the host has another page after it. GitHub and GitLab
    /// send a bare list (a full page means there may be more); Bitbucket says so with "next".
    static func parseBranchPage(host: Host, data: Data) -> (names: [String], hasMore: Bool) {
        let list = try? JSONSerialization.jsonObject(with: data)
        switch host {
        case .github, .gitlab:
            let items = (list as? [[String: Any]]) ?? []
            return (items.compactMap { $0["name"] as? String }, items.count >= branchPageSize)
        case .bitbucket:
            let object = list as? [String: Any]
            let items = (object?["values"] as? [[String: Any]]) ?? []
            return (items.compactMap { $0["name"] as? String }, object?["next"] is String && !items.isEmpty)
        case .direct:
            return ([], false)
        }
    }

    /// The address of page `page` (counted from 1) of a branch list. Every host takes `page=`; for
    /// Bitbucket this is used instead of following its "next" address, so only the host's own API is asked.
    static func branchPageURL(_ first: URL, page: Int) -> URL {
        guard page > 1, var parts = URLComponents(url: first, resolvingAgainstBaseURL: false) else { return first }
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "page" } + [URLQueryItem(name: "page", value: String(page))]
        return parts.url ?? first
    }

    static func fetchJSON(_ url: URL) async throws -> Data {
        #if canImport(FoundationNetworking)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-fsSL", "--proto", "=https", "--max-filesize", "5000000", "-A", "GitStrip/\(GitStripInfo.version)", url.absoluteString]
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure.http(0) }
        return data
        #else
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("GitStrip/\(GitStripInfo.version)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw Failure.http(code) }
        return data
        #endif
    }

    /// Lists a repository's branches, page by page, up to `maxBranchPages` pages. The first page must
    /// load; if a later one fails, the branches found so far are returned and marked incomplete.
    /// `fetch` is replaceable for tests (internal overload).
    public static func listBranches(_ target: Target) async throws -> Branches {
        try await listBranches(target, fetch: { try await fetchJSON($0) })
    }

    static func listBranches(_ target: Target, fetch: @Sendable (URL) async throws -> Data) async throws -> Branches {
        guard let api = branchAPI(for: target) else { return Branches(defaultBranch: nil, names: []) }
        async let repository = fetch(api.repository)
        var names: [String] = []
        var seen = Set<String>()
        var complete = true
        var page = 1
        while true {
            let data: Data
            if page == 1 { data = try await fetch(api.branches) } else {
                do { data = try await fetch(branchPageURL(api.branches, page: page)) } catch { complete = false; break }
            }
            let result = parseBranchPage(host: target.host, data: data)
            // A list that changes while it is read can repeat a name across pages.
            for name in result.names where seen.insert(name).inserted { names.append(name) }
            guard result.hasMore else { break }
            if page >= maxBranchPages { complete = false; break }
            page += 1
        }
        return Branches(defaultBranch: parseDefaultBranch(host: target.host, repository: try await repository),
                        names: names, complete: complete)
    }

    /// Scans every other branch of a linked repository and reports what they hold.
    ///
    /// The scam: the link (or its default branch) is clean, and you are asked to `git checkout docs`.
    /// Each other branch is downloaded as the host's own snapshot (no .git folder, so no hooks) and
    /// checked with every rule, contents included. Nothing is cloned and git is never run.
    /// `list` and `fetch` are replaceable for tests.
    public static func otherBranchFindings(
        _ target: Target, limit: Int = 20,
        list: @Sendable (Target) async throws -> Branches = { try await listBranches($0) },
        fetch: @Sendable (Target) async throws -> URL = { try await download($0, byteLimit: 1024 * 1024 * 1024) },
        progress: @Sendable (String) -> Void = { _ in }
    ) async -> [Finding] {
        guard target.host != .direct else { return [] }
        func unchecked(_ why: String, branches: [String] = []) -> [Finding] {
            var finding = Finding(kind: .gitHistory, loophole: "git-history-unchecked", action: .none,
                     relativePath: "", absolutePath: target.original, name: loc("Other branches not checked"),
                     trigger: loc("git checkout <branch>, or a link to another branch"),
                     summary: loc("\(why) Scammers often send a clean branch and then ask you to switch to another one. Check each branch's link with GitStrip before you use it."),
                     content: why, indicators: [], risk: .caution)
            finding.uncheckedBranches = branches
            return [finding]
        }
        let branches: Branches
        do { branches = try await list(target) } catch {
            return unchecked(loc("GitStrip could not list this repository's other branches (\(error.localizedDescription))."))
        }
        let scanned = target.ref ?? branches.defaultBranch
        var others = branches.names.filter { $0 != scanned }
        let skipped = max(0, others.count - limit)
        let beyondLimit = Array(others.dropFirst(limit))
        others = Array(others.prefix(limit))
        guard !others.isEmpty else {
            return skipped > 0 ? unchecked(loc("This repository has more branches than GitStrip checks."), branches: beyondLimit) : []
        }

        var text = ""
        var indicators: [Indicator] = []
        var line = 1
        var risky: [String] = []
        var failed: [String] = []
        var worst = RiskLevel.caution
        for (index, name) in others.enumerated() {
            progress(loc("Checking branch \(name) (\(index + 1) of \(others.count))…"))
            do {
                let branchTarget = try RemoteFetch.target(for: target.original.absoluteString, ref: name)
                let file = try await fetch(branchTarget)
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                let workspace = try Workspace(source: file, byteLimit: 1024 * 1024 * 1024, scanHistory: false)
                defer { workspace.cleanUp() }
                let report = try workspace.scanAll()
                let items = report.findings.filter { $0.strippable || $0.risk >= .high }
                guard !items.isEmpty else { continue }
                risky.append(name)
                text += loc("Branch \(name):") + "\n"; line += 1
                for item in items.prefix(60) {
                    let title = LoopholeCatalogue.get(item.loopholeID).title
                    // Snapshots start with one "<repo>-<branch>/" folder; drop it so paths read as in the repository.
                    let path = item.relativePath.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? item.relativePath
                    text += "  • \(path) — \(title) (\(item.risk.label))\n"
                    indicators.append(Indicator(ruleID: "branch-item", title: "\(path) — \(title)", detail: loc("On branch \(name)."),
                                                severity: item.risk, lines: [line]))
                    line += 1
                    worst = max(worst, item.risk)
                }
                if items.count > 60 { text += "  " + loc("…and \(items.count - 60) more") + "\n"; line += 1 }
                text += "\n"; line += 1
            } catch {
                failed.append(name)
            }
        }
        if !failed.isEmpty { text += loc("Could not check: \(failed.joined(separator: ", ")).") + "\n" }
        if skipped > 0 {
            text += (branches.complete
                ? loc("Only the first \(limit) other branches were checked; \(skipped) more were not.")
                : loc("Only the first \(limit) other branches were checked; at least \(skipped) more were not.")) + "\n"
        }
        let notChecked = failed + beyondLimit
        guard !risky.isEmpty else {
            return failed.isEmpty && skipped == 0 ? [] : unchecked(text.trimmingCharacters(in: .whitespacesAndNewlines), branches: notChecked)
        }
        var finding = Finding(
            kind: .gitHistory, loophole: "git-history", action: .none,
            relativePath: "", absolutePath: target.original, name: loc("Risky content on other branches"),
            trigger: loc("git checkout \(risky.first!), or opening a link to that branch"),
            summary: loc("Other branches of this repository hold things that would run or hide code once they are on disk (\(risky.prefix(4).joined(separator: ", ") + (risky.count > 4 ? "…" : ""))). Scammers often send a clean branch and then ask you to switch, for example git checkout docs. Do not clone this repository or switch to those branches."),
            content: text, indicators: indicators.sorted { $0.severity > $1.severity },
            risk: max(worst, .high))
        finding.uncheckedBranches = notChecked
        return [finding]
    }
}
