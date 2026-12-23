import Foundation

/// Packs a held original for investigators and malware researchers the standard way: inside a zip
/// encrypted with the password "infected". Antivirus software, mail servers and browsers cannot look
/// inside or extract it by themselves, so the sample cannot run or be unpacked by accident on the way.
/// MalwareBazaar, VirusTotal, vendors and CERTs all expect this convention.
public enum SampleExport {
    public static let password = "infected"

    /// Writes `<output>` (a .zip) holding the held file or folder under its original name, plus
    /// README.txt (what it is, hashes, the password). The held original is left where it is.
    public static func write(held: URL, originalName: String, record: EvidenceRecord?, to output: URL) throws {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("GitStrip-sample-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }

        // A name that says what it is and cannot be double-clicked by mistake after unzipping.
        let sampleName = ArchiveTool.splitName(URL(fileURLWithPath: originalName)).base
            .replacingOccurrences(of: "/", with: "_") + ".MALWARE-SAMPLE"
        let sample = stage.appendingPathComponent(sampleName)
        try fm.copyItem(at: held, to: sample)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sample.path)

        let exported = ISO8601DateFormatter().string(from: Date())
        let version = GitStripInfo.version
        var readme = loc("""
        GitStrip malware sample
        =======================

        DANGER: this archive contains a file GitStrip judged MALICIOUS. Do not extract it on a computer
        you use for anything else. It is provided for investigators and malware researchers only.

        Zip password: \(password)

        Original name: \(originalName)
        Exported: \(exported) by GitStrip \(version)

        """)
        if let record {
            let firstSeen = ISO8601DateFormatter().string(from: record.createdAt)
            let notAvailable = loc("n/a")
            let sha256 = record.source.digests?.sha256 ?? notAvailable
            let sha1 = record.source.digests?.sha1 ?? notAvailable
            let md5 = record.source.digests?.md5 ?? notAvailable
            let size = record.source.byteSize
            let findingCount = record.findings.count
            let seriousCount = record.findings.filter { $0.risk >= .high }.count
            readme += loc("""
            Evidence record: \(record.id)
            First seen by GitStrip: \(firstSeen)
            SHA-256: \(sha256)
            SHA-1:   \(sha1)
            MD5:     \(md5)
            Size:    \(size) bytes
            Findings: \(findingCount) (\(seriousCount) high or critical)

            """)
            for f in record.findings.prefix(40) {
                readme += "  - [\(f.risk.label)] \(f.loopholeTitle): \(f.location)\n"
            }
        }

        try readme.write(to: stage.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = stage
        // -r folders, -q quiet, -X no extra attributes, -y store symlinks as links (never follow them out of the sample).
        p.arguments = ["-r", "-q", "-X", "-y", "-P", password, output.path, sampleName, "README.txt"]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let message = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw GitStripError.archiveTool(loc("zip failed: \(String(decoding: message, as: UTF8.self))"))
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
    }
}
