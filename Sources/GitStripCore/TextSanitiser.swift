import Foundation

public struct DecodedText: Sendable {
    public let text: String
    public let isBinary: Bool
    public let isTruncated: Bool
    /// 1-based lines that contained invisible or direction-changing characters.
    public let hiddenCharacterLines: [Int]
}

/// Turns raw file bytes into text that is safe to show: nothing is interpreted,
/// and characters that could hide code (bidi overrides, zero-width spaces,
/// terminal escapes) are replaced with visible markers.
public enum TextSanitiser {
    public static let maxBytes = 2 * 1024 * 1024

    public static func decode(_ data: Data) -> DecodedText {
        let truncated = data.count > maxBytes
        let slice = data.prefix(maxBytes)
        let head = slice.prefix(8192)

        if let kind = binaryKind(of: Data(head)) ?? (head.contains(0) ? loc("unknown binary format") : nil) {
            let strings = printableStrings(in: Data(slice), minimumLength: 6, limit: 3000)
            var text = loc("[Binary file: \(kind)]") + "\n"
            text += loc("[It cannot be shown as text. These are the readable strings inside it:]") + "\n\n"
            text += strings.isEmpty ? loc("(no readable strings)") : strings.joined(separator: "\n")
            return DecodedText(text: text, isBinary: true, isTruncated: truncated, hiddenCharacterLines: [])
        }

        let raw = String(data: Data(slice), encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        let (clean, hidden) = sanitise(raw.replacingOccurrences(of: "\r\n", with: "\n"))
        return DecodedText(text: clean, isBinary: false, isTruncated: truncated, hiddenCharacterLines: hidden)
    }

    static func binaryKind(of head: Data) -> String? {
        let bytes = [UInt8](head.prefix(4))
        guard bytes.count >= 2 else { return nil }
        if bytes.count == 4 {
            switch (bytes[0], bytes[1], bytes[2], bytes[3]) {
            case (0xCF, 0xFA, 0xED, 0xFE), (0xCE, 0xFA, 0xED, 0xFE),
                 (0xFE, 0xED, 0xFA, 0xCF), (0xFE, 0xED, 0xFA, 0xCE):
                return loc("Mach-O program (compiled macOS executable)")
            case (0xCA, 0xFE, 0xBA, 0xBE):
                return loc("Mach-O universal program (compiled macOS executable)")
            case (0x7F, 0x45, 0x4C, 0x46):
                return loc("ELF program (compiled Linux executable)")
            default: break
            }
        }
        if bytes[0] == 0x4D && bytes[1] == 0x5A { return loc("Windows program (PE executable)") }
        return nil
    }

    static func printableStrings(in data: Data, minimumLength: Int, limit: Int) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        func flush() {
            if current.count >= minimumLength, let s = String(bytes: current, encoding: .ascii) {
                result.append(s)
            }
            current.removeAll(keepingCapacity: true)
        }
        for byte in data {
            if (0x20...0x7E).contains(byte) || byte == 0x09 {
                current.append(byte)
            } else {
                flush()
                if result.count >= limit { break }
            }
        }
        flush()
        return result
    }

    static func isHidden(_ v: UInt32) -> Bool {
        switch v {
        case 0x00AD, 0x061C, 0x180E, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF:
            return true
        default:
            return false
        }
    }

    static func sanitise(_ input: String) -> (String, [Int]) {
        var out = String.UnicodeScalarView()
        var hiddenLines: [Int] = []
        var line = 1
        func append(_ s: String) { out.append(contentsOf: s.unicodeScalars) }

        for scalar in input.unicodeScalars {
            let v = scalar.value
            if v == 0x0A {
                out.append(scalar)
                line += 1
            } else if v == 0x09 {
                out.append(scalar)
            } else if v < 0x20 || v == 0x7F || (0x80...0x9F).contains(v) {
                append(String(format: "⟦0x%02X⟧", v))
                if hiddenLines.last != line { hiddenLines.append(line) }
            } else if isHidden(v) {
                append(String(format: "⟦U+%04X⟧", v))
                if hiddenLines.last != line { hiddenLines.append(line) }
            } else {
                out.append(scalar)
            }
        }
        return (String(out), hiddenLines)
    }
}
