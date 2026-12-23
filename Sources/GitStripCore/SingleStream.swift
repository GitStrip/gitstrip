import Foundation
#if canImport(Compression)
import Compression
#endif

/// A single compressed file (`notes.md.gz`, `payload.js.bz2`) rather than an archive of files.
///
/// bsdtar only unpacks containers, so a lone compressed file is decompressed here into one file,
/// which is then checked like any other: a licence file comes out clean, while a script, a program or
/// an archive hidden inside is found. Nothing runs these files by itself (git, editors and npm never
/// decompress anything), but a project's own code can unpack one and run what is inside.
enum SingleStream {
    enum Format: String, Sendable {
        case gzip, bzip2, xz

        /// The suffix used when the file is written back, so the name still matches the contents.
        var suffix: String {
            switch self {
            case .gzip: return ".gz"
            case .bzip2: return ".bz2"
            case .xz: return ".xz"
            }
        }
    }

    /// The format, from the file's first bytes. `compress` (.Z) data is read by gzip too.
    static func format(of url: URL) -> Format? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let b = [UInt8]((try? handle.read(upToCount: 6)) ?? Data())
        guard b.count >= 3 else { return nil }
        if b[0] == 0x1F && (b[1] == 0x8B || b[1] == 0x9D) { return .gzip }
        if b[0] == 0x42 && b[1] == 0x5A && b[2] == 0x68 { return .bzip2 }
        if b.count == 6 && b == [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00] { return .xz }
        return nil
    }

    /// The name for the decompressed file: the compressed file's own name without its suffix.
    /// Never the name stored inside a gzip header, which whoever made the file chose freely.
    static func innerName(of url: URL) -> String {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        var base = name
        for suffix in [".gz", ".gzip", ".bz2", ".xz", ".z", ".tgz", ".tbz", ".tbz2", ".txz"] where lower.hasSuffix(suffix) {
            base = String(name.dropLast(suffix.count))
            if [".tgz", ".tbz", ".tbz2", ".txz"].contains(suffix) { base += ".tar" }
            break
        }
        if base == name { base += ".decompressed" }
        if base.isEmpty || base == "." || base == ".." || base.contains("/") { base = "decompressed" }
        return base
    }

    /// Decompresses `file` into `output`, stopping once more than `limit` bytes have come out.
    /// Throws `.overLimits` for a decompression bomb, and `.archiveTool` for damaged or unreadable data
    /// (including data after the end of the compressed stream, which gzip reports).
    static func decompress(_ file: URL, format: Format, to output: URL, limit: Int64) throws {
        #if canImport(Compression)
        if format == .xz {
            try transform(file, to: output, operation: .decompress, limit: limit)
            return
        }
        #endif
        guard let tool = tool(for: format) else {
            throw GitStripError.archiveTool(loc("No \(format.rawValue) decompressor is available on this computer, so \(file.lastPathComponent) could not be checked."))
        }
        try runFilter(tool, args: ["-dc", "--", file.path], input: nil, to: output, limit: limit, what: file.lastPathComponent)
    }

    /// Compresses `file` into `output` in `format` (used to write a cleaned file back).
    static func compress(_ file: URL, format: Format, to output: URL) throws {
        #if canImport(Compression)
        if format == .xz {
            try transform(file, to: output, operation: .compress, limit: .max)
            return
        }
        #endif
        guard let tool = tool(for: format) else {
            throw GitStripError.archiveTool(loc("No \(format.rawValue) compressor is available on this computer."))
        }
        // -n: no original name or time in the header.
        let args = format == .gzip ? ["-c", "-n", "-9"] : ["-c", "-9"]
        try runFilter(tool, args: args, input: file, to: output, limit: .max, what: file.lastPathComponent)
    }

    private static func tool(for format: Format) -> URL? {
        let name: String
        switch format {
        case .gzip: name = "gzip"
        case .bzip2: name = "bzip2"
        case .xz: name = "xz"
        }
        return ["/usr/bin", "/bin"].map { URL(fileURLWithPath: "\($0)/\(name)") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Runs a compression tool, streaming its output to `output` and stopping it past `limit` bytes.
    private static func runFilter(_ tool: URL, args: [String], input: URL?, to output: URL, limit: Int64, what: String) throws {
        let fm = FileManager.default
        guard fm.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let sink = try? FileHandle(forWritingTo: output) else {
            throw GitStripError.archiveTool(loc("Could not process \(what): the decompressed file could not be written."))
        }
        defer { try? sink.close() }
        let process = Process()
        process.executableURL = tool
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        if let input { process.standardInput = try FileHandle(forReadingFrom: input) } else { process.standardInput = FileHandle.nullDevice }
        try process.run()

        // Read stderr on its own thread so neither pipe fills up and blocks the tool.
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errBox.data = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        var written: Int64 = 0
        var overLimit = false
        while true {
            let chunk = out.fileHandleForReading.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            written += Int64(chunk.count)
            if written > limit {
                overLimit = true
                process.terminate()
                break
            }
            sink.write(chunk)
        }
        try? out.fileHandleForReading.close()
        group.wait()
        process.waitUntilExit()
        if overLimit {
            throw GitStripError.overLimits(loc("\(what) decompresses to more than \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)) — over GitStrip's limits. It may be a decompression bomb; it was not checked."))
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errBox.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitStripError.archiveTool(loc("Could not process \(what): \(message.isEmpty ? loc("the compressed data is damaged") : message)"))
        }
    }

    private final class DataBox: @unchecked Sendable { var data = Data() }

    #if canImport(Compression)
    /// xz through Apple's Compression framework (macOS ships no xz tool). Its LZMA mode reads and
    /// writes the .xz container.
    private static func transform(_ file: URL, to output: URL, operation: FilterOperation, limit: Int64) throws {
        let what = file.lastPathComponent
        guard let source = try? FileHandle(forReadingFrom: file),
              FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let sink = try? FileHandle(forWritingTo: output) else {
            throw GitStripError.archiveTool(loc("Could not process \(what): the decompressed file could not be written."))
        }
        defer { try? source.close(); try? sink.close() }
        var written: Int64 = 0
        do {
            let filter = try OutputFilter(operation, using: .lzma) { data in
                guard let data else { return }
                written += Int64(data.count)
                if written > limit { throw GitStripError.overLimits("") }
                sink.write(data)
            }
            while true {
                let chunk = try source.read(upToCount: 1 << 20) ?? Data()
                if chunk.isEmpty { break }
                try filter.write(chunk)
            }
            try filter.finalize()
        } catch GitStripError.overLimits {
            throw GitStripError.overLimits(loc("\(what) decompresses to more than \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)) — over GitStrip's limits. It may be a decompression bomb; it was not checked."))
        } catch {
            throw GitStripError.archiveTool(loc("Could not process \(what): the compressed data is damaged"))
        }
    }
    #endif
}
