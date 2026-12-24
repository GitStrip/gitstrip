import Foundation

/// Reads package.json the way npm does. npm uses JavaScript's JSON.parse, where the *last* of two
/// identical keys wins; Foundation's JSONSerialization keeps the first. A package.json with
/// `"scripts": {…harmless…}, "scripts": {"postinstall": …}` would otherwise hide its install script.
enum PackageJSON {
    /// The top-level object, or nil if npm would not read it either.
    static func object(_ data: Data) -> [String: Any]? {
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) } // npm strips a byte-order mark
        var parser = Parser(bytes: bytes)
        guard let value = parser.parseDocument() else {
            // Fall back to Foundation so nothing it reads is lost.
            return (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any]
        }
        return value as? [String: Any]
    }

    static func object(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return object(data)
    }

    private struct Parser {
        let bytes: [UInt8]
        var i = 0
        var depth = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func parseDocument() -> Any? {
            skipSpace()
            guard let value = parseValue() else { return nil }
            skipSpace()
            return i == bytes.count ? value : nil
        }

        mutating func skipSpace() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        }

        mutating func parseValue() -> Any? {
            guard i < bytes.count, depth < 512 else { return nil }
            switch bytes[i] {
            case UInt8(ascii: "{"): return parseObject()
            case UInt8(ascii: "["): return parseArray()
            case UInt8(ascii: "\""): return parseString()
            case UInt8(ascii: "t"): return literal("true", true)
            case UInt8(ascii: "f"): return literal("false", false)
            case UInt8(ascii: "n"): return literal("null", NSNull())
            default: return parseNumber()
            }
        }

        mutating func literal(_ word: String, _ value: Any) -> Any? {
            let w = Array(word.utf8)
            guard i + w.count <= bytes.count, Array(bytes[i..<(i + w.count)]) == w else { return nil }
            i += w.count
            return value
        }

        mutating func parseNumber() -> Any? {
            let start = i
            while i < bytes.count, "+-0123456789.eE".utf8.contains(bytes[i]) { i += 1 }
            guard i > start, let text = String(bytes: bytes[start..<i], encoding: .ascii), let number = Double(text) else { return nil }
            return number
        }

        mutating func parseObject() -> Any? {
            i += 1; depth += 1; defer { depth -= 1 }
            var result: [String: Any] = [:]
            skipSpace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return result }
            while true {
                skipSpace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: "\""), let key = parseString() else { return nil }
                skipSpace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { return nil }
                i += 1
                skipSpace()
                guard let value = parseValue() else { return nil }
                result[key] = value // the last one wins, as in JSON.parse
                skipSpace()
                guard i < bytes.count else { return nil }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "}") { i += 1; return result }
                return nil
            }
        }

        mutating func parseArray() -> Any? {
            i += 1; depth += 1; defer { depth -= 1 }
            var result: [Any] = []
            skipSpace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return result }
            while true {
                skipSpace()
                guard let value = parseValue() else { return nil }
                result.append(value)
                skipSpace()
                guard i < bytes.count else { return nil }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "]") { i += 1; return result }
                return nil
            }
        }

        mutating func parseString() -> String? {
            i += 1
            var out: [UInt16] = []
            var raw: [UInt8] = []
            func flush() { out += String(decoding: raw, as: UTF8.self).utf16; raw.removeAll() }
            while i < bytes.count {
                let b = bytes[i]
                if b == UInt8(ascii: "\"") { i += 1; flush(); return String(decoding: out, as: UTF16.self) }
                if b < 0x20 { return nil }
                if b == UInt8(ascii: "\\") {
                    flush()
                    guard i + 1 < bytes.count else { return nil }
                    let e = bytes[i + 1]
                    i += 2
                    switch e {
                    case UInt8(ascii: "\""): out.append(0x22)
                    case UInt8(ascii: "\\"): out.append(0x5C)
                    case UInt8(ascii: "/"): out.append(0x2F)
                    case UInt8(ascii: "b"): out.append(0x08)
                    case UInt8(ascii: "f"): out.append(0x0C)
                    case UInt8(ascii: "n"): out.append(0x0A)
                    case UInt8(ascii: "r"): out.append(0x0D)
                    case UInt8(ascii: "t"): out.append(0x09)
                    case UInt8(ascii: "u"):
                        guard i + 4 <= bytes.count, let s = String(bytes: bytes[i..<(i + 4)], encoding: .ascii),
                              let unit = UInt16(s, radix: 16) else { return nil }
                        out.append(unit)
                        i += 4
                    default: return nil
                    }
                    continue
                }
                raw.append(b)
                i += 1
            }
            return nil
        }
    }
}
