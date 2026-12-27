import Foundation

/// Looks inside ordinary project files for hidden or active content: disguised programs, data appended
/// to images, scripts in SVGs, PDF JavaScript and auto-actions, Office macros and double-clickable
/// programs. Files are only read as bytes: nothing is rendered, opened in a viewer or decoded as an image.
enum ContentInspector {
    struct Hit {
        let loophole: String
        let title: String
        let detail: String
        let severity: RiskLevel
        /// Extra text for the report (hidden data as readable strings, matched PDF names…).
        let evidence: String
    }

    static let maxInspectBytes = 64 * 1024 * 1024

    enum Kind: String {
        case macho = "Mach-O program", elf = "ELF program", pe = "Windows program", script = "script (#!)"
        case zip = "zip archive", gzip = "gzip data", bzip2 = "bzip2 data", xz = "xz data", sevenZip = "7z archive"
        case rar = "rar archive", pdf = "PDF", png = "PNG image", jpeg = "JPEG image", gif = "GIF image"
        case webp = "WebP image", ole = "Office (OLE) document", wasm = "WebAssembly module", java = "Java class"

        /// The name shown to people (the raw value stays English).
        var label: String {
            switch self {
            case .macho: return loc("Mach-O program")
            case .elf: return loc("ELF program")
            case .pe: return loc("Windows program")
            case .script: return loc("script (#!)")
            case .zip: return loc("zip archive")
            case .gzip: return loc("gzip data")
            case .bzip2: return loc("bzip2 data")
            case .xz: return loc("xz data")
            case .sevenZip: return loc("7z archive")
            case .rar: return loc("rar archive")
            case .pdf: return loc("PDF")
            case .png: return loc("PNG image")
            case .jpeg: return loc("JPEG image")
            case .gif: return loc("GIF image")
            case .webp: return loc("WebP image")
            case .ole: return loc("Office (OLE) document")
            case .wasm: return loc("WebAssembly module")
            case .java: return loc("Java class")
            }
        }
    }

    static func kind(of head: [UInt8]) -> Kind? {
        func starts(_ p: [UInt8]) -> Bool { head.count >= p.count && Array(head[0..<p.count]) == p }
        if starts([0xCF, 0xFA, 0xED, 0xFE]) || starts([0xCE, 0xFA, 0xED, 0xFE]) || starts([0xFE, 0xED, 0xFA, 0xCF]) || starts([0xFE, 0xED, 0xFA, 0xCE]) { return .macho }
        if starts([0xCA, 0xFE, 0xBA, 0xBE]) {
            // Fat Mach-O and Java class files share a magic number; Java's next bytes are a version >= 45.
            return head.count >= 8 && head[6] == 0 && head[7] >= 45 ? .java : .macho
        }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return .elf }
        if starts([0x4D, 0x5A]) { return .pe }
        if starts([0x23, 0x21]) { return .script }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) { return .zip }
        if starts([0x1F, 0x8B]) { return .gzip }
        if starts([0x42, 0x5A, 0x68]) { return .bzip2 }
        if starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .xz }
        if starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        if starts([0x52, 0x61, 0x72, 0x21]) { return .rar }
        if starts(Array("%PDF".utf8)) { return .pdf }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts(Array("GIF8".utf8)) { return .gif }
        if starts(Array("RIFF".utf8)) && head.count >= 12 && Array(head[8..<12]) == Array("WEBP".utf8) { return .webp }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return .ole }
        if starts([0x00, 0x61, 0x73, 0x6D]) { return .wasm }
        return nil
    }

    /// Extensions that promise harmless data. A program, script or archive behind one of these is disguised.
    static let dataExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "icns", "tif", "tiff", "heic", "avif", "svg",
        "mp3", "mp4", "mov", "wav", "ogg", "webm", "woff", "woff2", "ttf", "otf", "eot",
        "txt", "md", "json", "csv", "yml", "yaml", "xml", "html", "css", "log", "pdf", "lock", "map",
        "dat", "bin", "db", "sqlite", "key", "pem", "cert",
    ]

    static let expected: [String: Set<Kind>] = [
        "png": [.png], "jpg": [.jpeg], "jpeg": [.jpeg], "gif": [.gif], "webp": [.webp], "pdf": [.pdf],
    ]

    /// What each runnable file type is, for display (localised).
    static let runnableExtensions: [String: String] = [
        "command": loc("Terminal script (runs when double-clicked)"), "tool": loc("Terminal script (runs when double-clicked)"),
        "terminal": loc("Terminal settings file (can run a command)"), "scpt": loc("AppleScript"), "applescript": loc("AppleScript"),
        "scptd": loc("AppleScript bundle"), "workflow": loc("Automator workflow"), "pkg": loc("macOS installer package"),
        "mpkg": loc("macOS installer package"), "dmg": loc("Disk image"), "app": loc("macOS application"),
        "fileloc": loc("Location file (can open an app)"), "inetloc": loc("Internet location file"), "webloc": loc("Web location file"),
        "exe": loc("Windows program"), "scr": loc("Windows screensaver program"), "bat": loc("Windows batch script"),
        "cmd": loc("Windows batch script"), "ps1": loc("PowerShell script"), "vbs": loc("VBScript"), "vbe": loc("VBScript"),
        "js.lnk": loc("Windows shortcut"), "lnk": loc("Windows shortcut"), "msi": loc("Windows installer"), "hta": loc("HTML application"),
        "jse": loc("JScript"), "wsf": loc("Windows script"), "reg": loc("Windows registry file"),
    ]

    static let macroExtensions: Set<String> = ["docm", "dotm", "xlsm", "xltm", "xlam", "pptm", "potm", "ppam", "sldm"]

    static let sourceExtensions: Set<String> = ["js", "mjs", "cjs", "jsx", "ts", "tsx", "mts", "cts", "vue", "svelte", "astro",
                                                "py", "rb", "php", "sh", "bash", "zsh", "pl", "lua"]

    struct Verdict {
        var hits: [Hit] = []
        /// Text that should get the source-code checks instead (source extensions and #! scripts).
        var treatAsSource = false
    }

    /// Classifies one regular file (never a symbolic link). Default-deny: text is checked, recognised
    /// media and documents are checked structurally, and any other binary is reported as opaque.
    static func inspect(_ url: URL, size: Int, isExecutable: Bool) -> Verdict {
        var verdict = Verdict()
        verdict.hits = inspectHits(url, size: size, isExecutable: isExecutable, treatAsSource: &verdict.treatAsSource)
        return verdict
    }

    private static func inspectHits(_ url: URL, size: Int, isExecutable: Bool, treatAsSource: inout Bool) -> [Hit] {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        var hits: [Hit] = []

        if let what = runnableExtensions[ext] {
            hits.append(Hit(loophole: "macos-runnable", title: loc("\(what): .\(ext)"),
                            detail: loc("Runs or opens a program when double-clicked. Not needed to review code."),
                            severity: .high, evidence: ""))
        }
        if macroExtensions.contains(ext) || name == "vbaproject.bin" {
            hits.append(Hit(loophole: "office-macros", title: loc("Office macros (\(name))"),
                            detail: loc("This file holds Office macros, which run code when enabled."), severity: .high, evidence: ""))
        }

        guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return hits }
        defer { try? handle.close() }
        let headData = (try? handle.read(upToCount: 4096)) ?? Data()
        let head = [UInt8](headData)
        let actual = kind(of: head)

        // Python runs __pycache__/name.cpython-3xx.pyc instead of name.py when the source looks unchanged
        // (the .pyc records the .py's size and time, which an archive keeps), or always for an unchecked-hash
        // .pyc. So the code you read is not the code that runs.
        if ["pyc", "pyo"].contains(ext) {
            hits.append(Hit(loophole: "embedded-executable", title: loc("Compiled Python (.\(ext))"),
                            detail: loc("Python can run this compiled file instead of the .py source next to it, so the code you read may not be the code that runs. A project never needs to ship it; Python recreates it."),
                            severity: .high, evidence: ""))
            return hits
        }

        // Disguised files and programs.
        if let actual {
            let isProgram = [.macho, .elf, .pe, .wasm].contains(actual)
            let isArchiveOrScript = [.zip, .gzip, .bzip2, .xz, .sevenZip, .rar, .script].contains(actual)
            if dataExtensions.contains(ext), isProgram || isArchiveOrScript || (expected[ext].map { !$0.contains(actual) } ?? false) {
                if !(ext == "svg" && actual == .script) {
                    hits.append(Hit(loophole: "disguised-file", title: loc("Named .\(ext) but is really a \(actual.label)"),
                                    detail: loc("The file's contents do not match its name. Project code can load a disguised file and run it while it looks like an asset."),
                                    severity: isProgram || actual == .script ? .critical : .high, evidence: ""))
                }
            } else if isProgram {
                hits.append(Hit(loophole: "embedded-executable", title: loc("Compiled program (\(actual.label))"),
                                detail: isExecutable ? loc("Marked as executable.") : loc("A compiled program inside a source project."),
                                severity: .high, evidence: ""))
            }
            if actual == .ole, containsMacroMarkers(handle: handle, head: headData, size: size) {
                hits.append(Hit(loophole: "office-macros", title: loc("Office document with VBA macros"),
                                detail: loc("An old-format Office file containing a VBA project."), severity: .high, evidence: ""))
            }
        }

        // Content-specific checks need the whole file (capped).
        guard size <= maxInspectBytes else {
            if actual == nil && head.contains(0) {
                hits.append(opaque(isExecutable: isExecutable, note: loc("too large to inspect fully")))
            }
            return hits
        }
        try? handle.seek(toOffset: 0)
        guard let body = try? handle.readToEnd() else { return hits }
        let bytes = [UInt8](body)

        switch actual {
        case .png, .jpeg, .gif:
            if let end = imageEnd(bytes, kind: actual!), bytes.count - end > 16 {
                hits.append(appendedDataHit(Data(bytes[end...]), offset: end, isPDF: false))
            } else if imageEnd(bytes, kind: actual!) == nil {
                hits.append(Hit(loophole: "opaque-binary", title: loc("Malformed \(actual!.label)"),
                                detail: loc("The image structure is broken, so GitStrip cannot tell where the image ends and other data begins."),
                                severity: .high, evidence: ""))
            }
            return hits
        case .pdf:
            let found = pdfActiveNames(bytes)
            if !found.isEmpty {
                let launch = found.contains("/Launch") || found.contains("/EmbeddedFile") || found.contains("/JavaScript") || found.contains("/JS")
                hits.append(Hit(loophole: "pdf-active-content", title: loc("PDF with \(found.sorted().joined(separator: ", "))"),
                                detail: loc("These PDF features can run script, open programs, submit data or carry hidden files."),
                                severity: launch ? .critical : .high, evidence: loc("Active PDF names found: \(found.sorted().joined(separator: " "))")))
            }
            if let eof = lastRange(of: Array("%%EOF".utf8), in: bytes), bytes.count - eof > 64,
               bytes[eof...].contains(where: { $0 > 0x20 }) {
                hits.append(appendedDataHit(Data(bytes[eof...]), offset: eof, isPDF: true))
            }
            return hits
        case .some(let k) where recognisedBinary.contains(k) || isArchiveKind(k):
            return hits
        default:
            break
        }

        let isText = !head.contains(0) && (String(data: body.prefix(64 * 1024), encoding: .utf8) != nil || isMostlyPrintable(body.prefix(64 * 1024)))
        if !isText {
            if recognisedBinarySignature(head) { return hits }
            hits.append(opaque(isExecutable: isExecutable, note: nil))
            return hits
        }

        let text = String(decoding: body, as: UTF8.self)
        if sourceExtensions.contains(ext) || actual == .script {
            treatAsSource = true
            return hits
        }

        if ext == "svg" || isSVGDocument(text) {
            let patterns = [#"<script\b"#, #"\bon[a-z]+\s*="#, #"javascript\s*:"#, #"<foreignObject\b"#, #"<iframe\b"#, #"<embed\b"#]
            let matched = patterns.filter { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
            if !matched.isEmpty {
                hits.append(Hit(loophole: "svg-script", title: loc("SVG with script or event handlers"),
                                detail: loc("Runs JavaScript when opened in a browser or served by the app."),
                                severity: .high, evidence: loc("Matched: \(matched.joined(separator: ", "))")))
            }
        }
        for payload in encodedPayloads(text).prefix(20) {
            hits.append(Hit(loophole: "encoded-payload", title: loc("Line \(payload.line): encoded data that \(payload.what)"),
                            detail: loc("A long base64 or hex string in a data file that turns into code or a program when decoded. This is how payloads are smuggled in innocent-looking files."),
                            severity: .critical, evidence: loc("Line \(payload.line): \(payload.what)")))
        }
        let bidi = bidiLines(text)
        if !bidi.isEmpty {
            hits.append(Hit(loophole: "hidden-unicode", title: loc("Direction-changing characters on line(s) \(bidi.prefix(10).map(String.init).joined(separator: ", "))"),
                            detail: loc("Bidirectional control characters make text display in a different order from how it is read by programs."),
                            severity: .high, evidence: ""))
        }
        return hits
    }

    /// Whether the text is itself an SVG image (its root element is <svg>), not a page or component
    /// that merely contains an inline <svg>.
    static func isSVGDocument(_ text: String) -> Bool {
        var rest = Substring(text.prefix(4096))
        while true {
            rest = rest.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
            if rest.hasPrefix("<?") || rest.hasPrefix("<!--") || rest.lowercased().hasPrefix("<!doctype") {
                let close = rest.hasPrefix("<!--") ? "-->" : ">"
                guard let end = rest.range(of: close) else { return false }
                rest = rest[end.upperBound...]
                continue
            }
            return rest.lowercased().hasPrefix("<svg")
        }
    }

    private static func opaque(isExecutable: Bool, note: String?) -> Hit {
        let title: String
        switch (note, isExecutable) {
        case (nil, false): title = loc("Unrecognised binary data")
        case (nil, true): title = loc("Unrecognised binary data, marked executable")
        case (let note?, false): title = loc("Unrecognised binary data (\(note))")
        case (let note?, true): title = loc("Unrecognised binary data (\(note)), marked executable")
        }
        return Hit(loophole: "opaque-binary",
            title: title,
            detail: loc("Not text and not a format GitStrip can check, so it could contain anything. A code review does not need it."),
            severity: isExecutable ? .high : .caution, evidence: "")
    }

    private static func appendedDataHit(_ trailer: Data, offset: Int, isPDF: Bool) -> Hit {
        let trailerKind = kind(of: [UInt8](trailer.prefix(16)))
        let strings = TextSanitiser.printableStrings(in: trailer, minimumLength: 6, limit: 400)
        let indicators = Heuristics.analyse(strings.joined(separator: "\n"))
        var severity: RiskLevel = .high
        if trailerKind != nil || indicators.contains(where: { $0.severity >= .high }) || !encodedPayloads(strings.joined(separator: "\n")).isEmpty {
            severity = .critical
        }
        let title: String
        switch (isPDF, trailerKind) {
        case (false, nil): title = loc("\(trailer.count) bytes hidden after the end of the image")
        case (false, let k?): title = loc("\(trailer.count) bytes hidden after the end of the image (\(k.label))")
        case (true, nil): title = loc("\(trailer.count) bytes hidden after the end of the PDF")
        case (true, let k?): title = loc("\(trailer.count) bytes hidden after the end of the PDF (\(k.label))")
        }
        return Hit(loophole: "image-appended-data",
                   title: title,
                   detail: loc("Viewers ignore these bytes. They can carry a payload that project code extracts and runs."),
                   severity: severity,
                   evidence: loc("Hidden data begins at byte \(offset) (SHA-256 \(Hashing.sha256(trailer))).\nReadable strings in it:\n\(strings.prefix(200).joined(separator: "\n"))"))
    }

    static func isArchiveKind(_ k: Kind) -> Bool { [.zip, .gzip, .bzip2, .xz, .sevenZip, .rar].contains(k) }

    /// Binary formats that are checked above, or that have no way to carry runnable content worth more than a mention.
    static let recognisedBinary: Set<Kind> = [.webp, .ole, .java, .wasm]

    /// Other well-known binary formats: fonts, audio, video, icons, databases.
    static func recognisedBinarySignature(_ h: [UInt8]) -> Bool {
        func at(_ offset: Int, _ p: [UInt8]) -> Bool { h.count >= offset + p.count && Array(h[offset..<(offset + p.count)]) == p }
        let ascii: (String) -> [UInt8] = { Array($0.utf8) }
        return at(0, [0x00, 0x00, 0x01, 0x00]) || at(0, [0x00, 0x00, 0x02, 0x00])      // ico, cur
            || at(0, ascii("BM")) || at(0, ascii("II*\u{0}")) || at(0, ascii("MM\u{0}*")) // bmp, tiff
            || at(0, ascii("icns")) || at(0, ascii("8BPS"))                              // icns, psd
            || at(0, ascii("wOFF")) || at(0, ascii("wOF2")) || at(0, ascii("OTTO"))     // fonts
            || at(0, [0x00, 0x01, 0x00, 0x00]) || at(0, ascii("true")) || at(0, ascii("ttcf"))
            || at(0, ascii("ID3")) || at(0, [0xFF, 0xFB]) || at(0, [0xFF, 0xF3]) || at(0, [0xFF, 0xF2]) // mp3
            || at(4, ascii("ftyp"))                                                      // mp4, mov, heic, avif, m4a
            || (at(0, ascii("RIFF")) && (at(8, ascii("WAVE")) || at(8, ascii("AVI "))))
            || at(0, ascii("OggS")) || at(0, ascii("fLaC")) || at(0, [0x1A, 0x45, 0xDF, 0xA3]) // ogg, flac, webm/mkv
            || at(0, ascii("SQLite format 3")) || at(0, [0x00, 0x00, 0x00, 0x01, 0x42, 0x75, 0x64, 0x31]) // sqlite, .DS_Store
            || at(0, ascii("bplist")) || at(0, ascii("\u{0}asm"))
    }

    static func isMostlyPrintable(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        let printable = data.filter { (0x20...0x7E).contains($0) || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D || $0 >= 0x80 }.count
        return Double(printable) / Double(data.count) > 0.95
    }

    static func lastRange(of pattern: [UInt8], in b: [UInt8]) -> Int? {
        guard b.count >= pattern.count else { return nil }
        var i = b.count - pattern.count
        while i >= 0 {
            if b[i] == pattern[0] && Array(b[i..<(i + pattern.count)]) == pattern { return i + pattern.count }
            i -= 1
        }
        return nil
    }

    /// 1-based lines containing bidirectional control characters.
    static func bidiLines(_ text: String) -> [Int] {
        var result: [Int] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if line.unicodeScalars.contains(where: { (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value) || $0.value == 0x061C }) {
                result.append(index + 1)
            }
        }
        return result
    }

    // MARK: - Encoded payloads

    private static let base64Run = try! NSRegularExpression(pattern: #"[A-Za-z0-9+/_-]{200,}={0,2}"#)
    private static let hexRun = try! NSRegularExpression(pattern: #"(?:[0-9a-fA-F]{2}){150,}"#)

    /// Long base64 or hex strings that decode (forwards or reversed) to a program, archive, script or code.
    static func encodedPayloads(_ text: String) -> [(line: Int, what: String)] {
        var found: [(Int, String)] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() where line.count >= 200 {
            let range = NSRange(line.startIndex..., in: line)
            var candidates: [(String, Bool)] = []
            for m in base64Run.matches(in: line, range: range).prefix(10) {
                if let r = Range(m.range, in: line) { candidates.append((String(line[r]), false)) }
            }
            for m in hexRun.matches(in: line, range: range).prefix(10) {
                if let r = Range(m.range, in: line) { candidates.append((String(line[r]), true)) }
            }
            for (candidate, isHex) in candidates {
                for variant in [candidate, String(candidate.reversed())] {
                    let decoded = isHex ? decodeHex(variant) : decodeBase64(variant)
                    if let decoded, let what = describeDecoded(decoded) {
                        found.append((index + 1, what))
                        break
                    }
                }
                if found.count >= 50 { return found }
            }
        }
        return found
    }

    private static func decodeBase64(_ s: String) -> Data? {
        var b = String(s.prefix(1_400_000)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b = b.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    private static func decodeHex(_ s: String) -> Data? {
        var data = Data(capacity: s.count / 2)
        var chars = Substring(s.prefix(2_000_000))
        while chars.count >= 2 {
            guard let v = UInt8(chars.prefix(2), radix: 16) else { return nil }
            data.append(v)
            chars = chars.dropFirst(2)
        }
        return data
    }

    /// What decoded data is, if it is something worth flagging.
    private static func describeDecoded(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(64))
        if let k = kind(of: head), ![.png, .jpeg, .gif, .webp, .pdf].contains(k) {
            return loc("decodes to a \(k.label)")
        }
        if recognisedBinarySignature(head) { return nil }
        guard isMostlyPrintable(data.prefix(64 * 1024)) else { return nil }
        let decodedText = String(decoding: data.prefix(256 * 1024), as: UTF8.self)
        let serious = Heuristics.analyse(decodedText).filter { $0.severity >= .high && $0.ruleID != "obfuscation" }
        guard let top = serious.max(by: { $0.severity < $1.severity }) else { return nil }
        return loc("decodes to code that \(top.title.prefix(1).lowercased() + top.title.dropFirst())")
    }

    /// Offset just past the image's real end, or nil if the end cannot be found.
    static func imageEnd(_ b: [UInt8], kind: Kind) -> Int? {
        switch kind {
        case .png:
            // Walk the chunks: length(4) type(4) data(length) crc(4).
            var i = 8
            while i + 12 <= b.count {
                let length = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
                let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .ascii)
                let next = i + 12 + length
                guard length >= 0, next <= b.count else { return nil }
                if type == "IEND" { return next }
                i = next
            }
            return nil
        case .jpeg:
            // Last end-of-image marker.
            var i = b.count - 2
            while i >= 2 {
                if b[i] == 0xFF && b[i + 1] == 0xD9 { return i + 2 }
                i -= 1
            }
            return nil
        case .gif:
            // Last trailer byte followed only by padding is the end; anything after is appended.
            guard let last = b.lastIndex(of: 0x3B) else { return nil }
            return last + 1
        default:
            return nil
        }
    }

    static let pdfActiveNames: [String] = ["/JavaScript", "/JS", "/OpenAction", "/AA", "/Launch", "/EmbeddedFile",
                                           "/RichMedia", "/XFA", "/SubmitForm", "/ImportData", "/GoToR", "/GoToE"]

    /// Finds active PDF names in the raw file and inside Flate-compressed streams (object streams included).
    static func pdfActiveNames(_ bytes: [UInt8]) -> Set<String> {
        var found = Set<String>()
        func scan(_ data: [UInt8]) {
            let text = decodePDFNames(String(decoding: data, as: UTF8.self))
            for name in pdfActiveNames {
                // A name ends at a delimiter, so /JS does not match /JSON.
                let pattern = NSRegularExpression.escapedPattern(for: name) + #"(?![A-Za-z0-9])"#
                if text.range(of: pattern, options: .regularExpression) != nil { found.insert(name) }
            }
        }
        scan(bytes)
        #if canImport(Darwin)
        // Compressed streams are opened on macOS only (Foundation on Linux has no zlib API); on Linux,
        // PDFs whose active content is inside compressed streams are rated only from what is visible.
        var inflatedTotal = 0
        for stream in flateStreams(bytes) where inflatedTotal < 32 * 1024 * 1024 {
            // PDF Flate streams carry a 2-byte zlib header; Compression's zlib reads raw deflate.
            // Each stream is inflated in pieces and cut off at 8 MB, so a stream that would inflate to
            // gigabytes is never held in memory whole.
            guard stream.count > 2 else { continue }
            let inflated = SingleStream.inflatePrefix(Data(stream.dropFirst(2)), max: 8 * 1024 * 1024)
            guard !inflated.isEmpty else { continue }
            inflatedTotal += inflated.count
            scan([UInt8](inflated))
        }
        #endif
        return found
    }

    /// PDF names may hide letters as #xx escapes (/J#61vaScript).
    static func decodePDFNames(_ text: String) -> String {
        guard text.contains("#") else { return text }
        var out = ""
        var chars = Substring(text)
        while let c = chars.first {
            chars = chars.dropFirst()
            if c == "#", chars.count >= 2, let v = UInt8(chars.prefix(2), radix: 16), v >= 0x21, v <= 0x7E {
                out.append(Character(UnicodeScalar(v)))
                chars = chars.dropFirst(2)
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Byte ranges of `stream … endstream` bodies whose dictionary mentions FlateDecode.
    static func flateStreams(_ b: [UInt8]) -> [[UInt8]] {
        let start = Array("stream".utf8), end = Array("endstream".utf8)
        var result: [[UInt8]] = []
        var i = 0
        func match(_ p: [UInt8], at k: Int) -> Bool { k + p.count <= b.count && Array(b[k..<(k + p.count)]) == p }
        while i < b.count && result.count < 5000 {
            guard let s = (i..<max(i, b.count - start.count)).first(where: { b[$0] == 0x73 && match(start, at: $0) }) else { break }
            // Skip "endstream" matches.
            if s >= 3 && match(end, at: s - 3) { i = s + start.count; continue }
            let dictStart = max(0, s - 512)
            let dict = String(decoding: b[dictStart..<s], as: UTF8.self)
            var bodyStart = s + start.count
            if bodyStart < b.count && b[bodyStart] == 0x0D { bodyStart += 1 }
            if bodyStart < b.count && b[bodyStart] == 0x0A { bodyStart += 1 }
            guard let e = (bodyStart..<max(bodyStart, b.count - end.count + 1)).first(where: { b[$0] == 0x65 && match(end, at: $0) }) else { break }
            if decodePDFNames(dict).contains("FlateDecode") { result.append(Array(b[bodyStart..<e])) }
            i = e + end.count
        }
        return result
    }

    private static func containsMacroMarkers(handle: FileHandle, head: Data, size: Int) -> Bool {
        try? handle.seek(toOffset: 0)
        guard let data = try? handle.read(upToCount: min(size, maxInspectBytes)) else { return false }
        let ascii = Data("_VBA_PROJECT".utf8)
        let utf16 = "_VBA_PROJECT".data(using: .utf16LittleEndian)!
        return data.range(of: ascii) != nil || data.range(of: utf16) != nil
    }

    /// High-confidence red flags in a source file: only critical patterns, hidden characters, or several high ones.
    static func sourceRedFlags(_ indicators: [Indicator]) -> Bool {
        indicators.contains { $0.severity == .critical || $0.ruleID == "hidden-characters" }
            || Set(indicators.filter { $0.severity == .high }.map(\.ruleID)).count >= 4
    }
}
