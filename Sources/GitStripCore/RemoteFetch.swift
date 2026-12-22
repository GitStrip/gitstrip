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
            case .notALink: return "That does not look like a web link. Paste the full address, starting with https://."
            case .unsupported(let why): return why
            case .http(let code):
                return code == 404 ? "The server says there is nothing at that address (404). The repository may be private, deleted, or the branch name may be wrong."
                                   : "The download failed (HTTP \(code))."
            case .tooLarge(let bytes): return "The download is larger than GitStrip's limit (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))."
            case .notAnArchive(let type): return "The link did not lead to an archive GitStrip can check (the server sent \(type)). If it is a cloud-drive page, download the file in your browser and drop it on GitStrip without opening it."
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
        guard scheme == "https" || scheme == "http" else { throw Failure.unsupported("Only http and https links can be checked.") }
        let given = explicitRef?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        var parts = url.path.split(separator: "/").map(String.init)

        func repo(_ name: String) -> String { name.hasSuffix(".git") ? String(name.dropLast(4)) : name }
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))) ?? s }

        switch host {
        case "github.com", "www.github.com":
            guard parts.count >= 2 else { throw Failure.unsupported("That GitHub link does not name a repository (it should look like github.com/owner/project).") }
            let owner = parts[0], name = repo(parts[1])
            var ref = given
            if ref == nil, parts.count >= 4, ["tree", "commit", "blob"].contains(parts[2]) { ref = parts[3...].joined(separator: "/") }
            let download = URL(string: "https://codeload.github.com/\(enc(owner))/\(enc(name))/zip/\(enc(ref ?? "HEAD"))")!
            return Target(host: .github, original: url, download: download, ref: ref, suggestedName: "\(name)-\(ref ?? "default").zip".sanitisedFileName)
        case "gitlab.com", "www.gitlab.com":
            if let dash = parts.firstIndex(of: "-") { parts = Array(parts[..<dash]) + Array(parts[(dash + 1)...]) }
            guard parts.count >= 2 else { throw Failure.unsupported("That GitLab link does not name a project.") }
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
            guard parts.count >= 2 else { throw Failure.unsupported("That Bitbucket link does not name a repository.") }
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
        let contentType = "an unknown type"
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
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "an unknown type"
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
