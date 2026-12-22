import Foundation

/// Reads a zip's two file lists directly, without libarchive: the central directory at the end
/// (what Finder, unzip and most libraries show) and the local header in front of each file's data
/// (what streaming extractors use). A crafted zip can make them disagree, so different tools
/// extract different files. Only the structure is read — no file is decompressed.
public enum ZipStructure {
    public struct Mismatch: Sendable, Equatable {
        public let central: String
        public let local: String?
    }

    public struct Report: Sendable {
        public var centralNames: [String] = []
        /// Entries whose local header names a different file (or is missing/corrupt).
        public var mismatches: [Mismatch] = []
        /// Local headers found by walking the file from the start that no central entry points at.
        public var unreferencedLocal: [String] = []
        /// Bytes before the first local header (data prepended to the zip, e.g. a script or a second file).
        public var prefixBytes: Int = 0
        public var parsed = false

        public var isConsistent: Bool { mismatches.isEmpty && unreferencedLocal.isEmpty }
    }

    static let maxSize = 4 * 1024 * 1024 * 1024   // the file is memory-mapped; larger zips are not parsed

    public static func inspect(_ url: URL) -> Report {
        var report = Report()
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count >= 22, data.count < maxSize else { return report }

        func u16(_ o: Int) -> Int { o + 2 <= data.count ? Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8 : -1 }
        func u32(_ o: Int) -> Int { o + 4 <= data.count ? u16(o) | u16(o + 2) << 16 : -1 }
        func name(_ o: Int, _ n: Int) -> String? {
            guard o >= 0, n >= 0, o + n <= data.count else { return nil }
            let slice = data[(data.startIndex + o)..<(data.startIndex + o + n)]
            return String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        }

        // End of central directory: last "PK\5\6" within the final 64 KB + 22 bytes.
        var eocd = -1
        var o = data.count - 22
        let floor = max(0, data.count - 22 - 65_535)
        while o >= floor {
            if u32(o) == 0x0605_4b50 { eocd = o; break }
            o -= 1
        }
        guard eocd >= 0 else { return report }
        var count = u16(eocd + 10)
        var cdOffset = u32(eocd + 16)

        // Zip64: the real values live in the zip64 end record.
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF, eocd >= 20, u32(eocd - 20) == 0x0706_4b50 {
            let rec = u32(eocd - 20 + 8)   // low 32 bits are enough under the 4 GB cap
            if rec >= 0, u32(rec) == 0x0606_4b50 {
                count = u32(rec + 32)
                cdOffset = u32(rec + 48)
            }
        }
        guard cdOffset >= 0, cdOffset < data.count else { return report }

        var referenced = Set<Int>()
        var p = cdOffset
        for _ in 0..<min(count, 300_000) {
            guard u32(p) == 0x0201_4b50 else { break }
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let localOffset = u32(p + 42)
            guard let central = name(p + 46, nameLen) else { break }
            report.centralNames.append(central)
            referenced.insert(localOffset)
            if localOffset >= 0, u32(localOffset) == 0x0403_4b50 {
                let local = name(localOffset + 30, u16(localOffset + 26))
                if local != central { report.mismatches.append(Mismatch(central: central, local: local)) }
            } else {
                report.mismatches.append(Mismatch(central: central, local: nil))
            }
            p += 46 + nameLen + extraLen + commentLen
        }
        report.parsed = true
        report.prefixBytes = referenced.min() ?? 0

        // Walk local headers from the first one, as a streaming extractor would, while sizes are known.
        var q = report.prefixBytes
        var walked = 0
        while q >= 0, q + 30 <= cdOffset, u32(q) == 0x0403_4b50, walked < 300_000 {
            let flags = u16(q + 6)
            let compressed = u32(q + 18)
            let nameLen = u16(q + 26), extraLen = u16(q + 28)
            if !referenced.contains(q), let n = name(q + 30, nameLen) { report.unreferencedLocal.append(n) }
            if flags & 0x08 != 0 || compressed == 0xFFFF_FFFF { break }   // size only in a trailing descriptor
            q += 30 + nameLen + extraLen + compressed
            walked += 1
        }
        return report
    }
}
