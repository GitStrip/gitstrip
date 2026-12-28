import Foundation

/// Extracts and creates archives with the system's bsdtar (libarchive).
/// bsdtar refuses absolute paths, `..` entries and extraction through symbolic links by default,
/// and nothing from the archive is ever run.
public enum ArchiveTool {
    static let bsdtar = URL(fileURLWithPath: "/usr/bin/bsdtar")

    /// Given on every read, so bsdtar never asks for a password. Without it bsdtar asks at the terminal
    /// for a password-protected archive, and a scan run from a terminal stops there, waiting for input
    /// it can never get; with no terminal it asks thousands of times before giving up. With it, bsdtar
    /// fails at once with "Incorrect passphrase" and the archive is reported as password-protected.
    static let noPassphrase = ["--passphrase", "gitstrip-never-asks-for-a-password"]

    /// bsdtar needs a UTF-8 locale to read non-ASCII names. Apps opened from Finder, and minimal Linux
    /// systems, often have none, which would make good archives look broken.
    static var toolEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        #if os(macOS)
        env["LC_ALL"] = "en_US.UTF-8"
        #else
        env["LC_ALL"] = "C.UTF-8"
        #endif
        return env
    }

    /// Compound suffixes first so `.tar.gz` wins over `.gz`.
    static let suffixes = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz4", ".tar.lzma", ".tar.lz", ".tar.lzo", ".tar.z",
                           ".zip", ".tgz", ".tbz", ".tbz2", ".txz", ".tzst", ".tlz4", ".tlz", ".taz", ".tar", ".7z", ".rar",
                           ".cpio", ".xar", ".cab", ".iso", ".lha", ".lzh", ".ar", ".deb", ".rpm",
                           ".gz", ".bz2", ".xz", ".zst", ".lz4", ".lzma", ".lz", ".z",
                           ".jar", ".war", ".ear", ".whl", ".nupkg", ".vsix", ".apk", ".ipa", ".xpi"]

    /// Formats bsdtar can write back. Anything else is repacked as zip.
    static let writable: Set<String> = [".tar.gz", ".tar.bz2", ".tar.xz", ".zip", ".tgz", ".tbz",
                                        ".tbz2", ".txz", ".tar", ".7z", ".jar"]

    public static func suffix(of url: URL) -> String? {
        let name = url.lastPathComponent.lowercased()
        return suffixes.first { name.hasSuffix($0) && name.count > $0.count }
    }

    /// By name only (cheap). Use `looksLikeArchive` to check the file's contents too.
    public static func isArchive(_ url: URL) -> Bool { suffix(of: url) != nil }

    /// Checks the file signature, so an archive renamed to hide it is still found.
    public static func looksLikeArchive(_ url: URL) -> Bool {
        if isArchive(url) { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 0x8006), data.count >= 6 else { return false }
        if data.count >= 0x8006, String(bytes: data[0x8001..<0x8006], encoding: .ascii) == "CD001" { return true } // ISO 9660
        let b = [UInt8](data)
        if b[0] == 0x50 && b[1] == 0x4B && (b[2] == 0x03 || b[2] == 0x05 || b[2] == 0x07) { return true } // zip
        if b[0] == 0x1F && b[1] == 0x8B { return true }                                                   // gzip
        if b[0] == 0x42 && b[1] == 0x5A && b[2] == 0x68 { return true }                                   // bzip2
        if b[0..<6] == [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00] { return true }                               // xz
        if b[0..<6] == [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C] { return true }                               // 7z
        if b[0..<4] == [0x52, 0x61, 0x72, 0x21] { return true }                                           // rar
        if b[0..<4] == [0x28, 0xB5, 0x2F, 0xFD] { return true }                                           // zstd
        if b[0..<4] == [0x04, 0x22, 0x4D, 0x18] { return true }                                           // lz4
        if b[0..<4] == [0x4C, 0x5A, 0x49, 0x50] { return true }                                           // lzip
        if b[0..<4] == [0x78, 0x61, 0x72, 0x21] { return true }                                           // xar
        if b[0..<4] == [0x4D, 0x53, 0x43, 0x46] { return true }                                           // cab
        if b[0..<4] == [0xED, 0xAB, 0xEE, 0xDB] { return true }                                           // rpm
        if b[0..<5] == [0x30, 0x37, 0x30, 0x37, 0x30] { return true }                                     // cpio (ASCII)
        if (b[0] == 0xC7 && b[1] == 0x71) || (b[0] == 0x71 && b[1] == 0xC7) { return true }               // cpio (binary)
        if b.count >= 8, b[0..<8] == [0x21, 0x3C, 0x61, 0x72, 0x63, 0x68, 0x3E, 0x0A] { return true }       // ar / deb
        if b[0] == 0x1F && (b[1] == 0x9D || b[1] == 0xA0) { return true }                                 // compress
        if b.count >= 262, String(bytes: b[257..<262], encoding: .ascii) == "ustar" { return true }       // tar
        return false
    }

    /// The file name without its archive suffix, and the suffix.
    public static func splitName(_ url: URL) -> (base: String, suffix: String) {
        let name = url.lastPathComponent
        if let s = suffix(of: url) { return (String(name.dropLast(s.count)), String(name.suffix(s.count))) }
        return ((name as NSString).deletingPathExtension, "." + url.pathExtension)
    }

    /// The suffix a cleaned copy should use: the same format if bsdtar can write it, otherwise zip.
    public static func outputSuffix(for url: URL) -> String {
        let s = splitName(url).suffix
        if writable.contains(s.lowercased()) { return s }
        if [".gz", ".bz2", ".xz"].contains(s.lowercased()) { return ".tar" + s }
        return ".zip"
    }

    public static func extract(_ archive: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // No -P: keeps bsdtar's protections against path traversal. No -p: no setuid bits restored.
        // Extended attributes, ACLs, file flags and macOS metadata from the archive are never applied.
        try ScanActivity.during("opening \(archive.lastPathComponent)") {
            try run(extractArguments(archive, to: destination), what: archive.lastPathComponent)
        }
    }

    static func extractArguments(_ archive: URL, to destination: URL) -> [String] {
        ["-x", "--no-same-owner", "--no-mac-metadata", "--no-xattrs", "--no-acls", "--no-fflags"] + noPassphrase +
            ["-f", archive.path, "-C", destination.path]
    }

    /// Packs the contents of `folder` into `output`; the format comes from the output's suffix.
    /// - Parameter formatSuffix: forces a format (e.g. ".zip") when the output name has no archive suffix.
    public static func create(from folder: URL, to output: URL, formatSuffix: String? = nil) throws {
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        let suffix = (formatSuffix ?? self.suffix(of: output) ?? ".zip").lowercased()
        var args = ["-c", "--no-mac-metadata", "-f", output.path, "-C", folder.path]
        switch suffix {
        case ".zip", ".jar": args.insert(contentsOf: ["--format", "zip"], at: 1)
        case ".7z": args.insert(contentsOf: ["--format", "7zip"], at: 1)
        case ".tar.gz", ".tgz": args.insert(contentsOf: ["--format", "pax", "-z"], at: 1)
        case ".tar.bz2", ".tbz", ".tbz2": args.insert(contentsOf: ["--format", "pax", "-j"], at: 1)
        case ".tar.xz", ".txz": args.insert(contentsOf: ["--format", "pax", "-J"], at: 1)
        default: args.insert(contentsOf: ["--format", "pax"], at: 1)
        }
        if entries.isEmpty {
            // bsdtar needs at least one entry; an empty archive needs an empty file list.
            args += ["-T", "/dev/null"]
        } else {
            args += ["--"] + entries
        }
        try run(args, what: output.lastPathComponent)
    }

    public struct Listing: Sendable {
        public let names: [String]
        public let declaredBytes: Int64
    }

    /// Entry names and declared total size, without extracting.
    /// - Parameter streaming: read from a pipe, so zip files are read by their local headers
    ///   (as streaming tools do) instead of their central directory.
    public static func list(_ archive: URL, streaming: Bool = false) throws -> Listing {
        let verbose = try capture(["-tv"] + noPassphrase + ["-f", streaming ? "-" : archive.path], stdin: streaming ? archive : nil,
                                  what: archive.lastPathComponent)
        let plain = try capture(["-t"] + noPassphrase + ["-f", streaming ? "-" : archive.path], stdin: streaming ? archive : nil,
                                what: archive.lastPathComponent)
        var total: Int64 = 0
        for line in verbose.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            if fields.count > 4, let size = Int64(fields[4]) { total += size }
        }
        return Listing(names: plain.split(separator: "\n").map(String.init), declaredBytes: total)
    }

    public static func isZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let b = [UInt8]((try? handle.read(upToCount: 4)) ?? Data())
        return b.count == 4 && b[0] == 0x50 && b[1] == 0x4B && (b[2] == 0x03 || b[2] == 0x05)
    }

    private static func capture(_ args: [String], stdin: URL?, what: String) throws -> String {
        let process = Process()
        process.executableURL = bsdtar
        process.arguments = args
        process.environment = toolEnvironment
        let out = Pipe(), errors = Pipe()
        process.standardOutput = out
        process.standardError = errors
        if let stdin { process.standardInput = try FileHandle(forReadingFrom: stdin) } else { process.standardInput = FileHandle.nullDevice }
        try process.run()
        Housekeeping.track(process)
        defer { Housekeeping.untrack(process) }
        // Read both pipes concurrently so neither fills up and blocks bsdtar.
        final class Box: @unchecked Sendable { var data = Data() }   // written once, read after group.wait()
        let errBox = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errBox.data = errors.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw describe(String(decoding: errBox.data, as: UTF8.self), what: what)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Why an archive could not be opened, decided from bsdtar's own (English) output rather than
    /// from the message shown to people, which may be translated.
    enum Failure { case locked, hostile }

    private static let failureLock = NSLock()
    nonisolated(unsafe) private static var failures: [String: Failure] = [:]

    /// Whether `error` came from a password-protected archive, or from one built to attack the extractor.
    static func failure(of error: Error) -> Failure? {
        if case GitStripError.overLimits = error { return .hostile }
        guard case GitStripError.archiveTool(let message) = error else { return nil }
        failureLock.lock(); defer { failureLock.unlock() }
        return failures[message]
    }

    private static func noting(_ failure: Failure, _ message: String) -> GitStripError {
        failureLock.lock(); defer { failureLock.unlock() }
        failures[message] = failure
        return .archiveTool(message)
    }

    static func describe(_ raw: String, what: String) -> GitStripError {
        let message = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.localizedCaseInsensitiveContains("encrypt") || message.localizedCaseInsensitiveContains("passphrase") {
            return noting(.locked, loc("\(what) is password-protected, so it cannot be checked. Treat it as unsafe."))
        }
        if message.contains("..") || message.localizedCaseInsensitiveContains("absolute") || message.localizedCaseInsensitiveContains("symlink") {
            return noting(.hostile, loc("\(what) contains entries that try to write outside the folder it is extracted into (\(message)). That is a hallmark of a malicious archive — do not extract it with any tool."))
        }
        return .archiveTool(loc("Could not process \(what): \(message.isEmpty ? loc("bsdtar failed") : message)"))
    }

    private static func run(_ args: [String], what: String) throws {
        let process = Process()
        process.executableURL = bsdtar
        process.arguments = args
        var env = toolEnvironment
        env["COPYFILE_DISABLE"] = "1"   // no ._ AppleDouble files
        process.environment = env
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        Housekeeping.track(process)
        defer { Housekeeping.untrack(process) }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw describe(String(decoding: data, as: UTF8.self), what: what)
        }
    }
}

/// The real path of an existing file or folder (symbolic links resolved, `/var` → `/private/var`),
/// or the standardised path when it does not exist.
public func canonicalURL(_ url: URL) -> URL {
    guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL }
    defer { free(resolved) }
    return URL(fileURLWithPath: String(cString: resolved))
}

/// Compares paths without the `/private` prefix macOS adds to `/var`, `/tmp` and `/etc`,
/// because FileManager reports the same file both ways.
public func comparablePath(_ url: URL) -> String {
    let path = url.standardizedFileURL.path
    for prefix in ["/private/var/", "/private/tmp/", "/private/etc/"] where path.hasPrefix(prefix) {
        return String(path.dropFirst("/private".count))
    }
    return path
}
