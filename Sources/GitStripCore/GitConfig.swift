import Foundation

/// Reads git config files the way git does, and rebuilds them from a safe list.
///
/// Rebuilding (rather than deleting known-bad lines) is what makes this robust: a setting GitStrip
/// has never heard of, or one written in a form the parser misreads, is simply not carried over.
public enum GitConfig {
    public struct Entry: Sendable, Equatable {
        /// 1-based line where the entry starts.
        public let line: Int
        public let section: String       // lowercased
        public let subsection: String?   // case-sensitive
        public let key: String           // lowercased
        public let value: String
        /// True when written on the same line as its [section] header.
        public let sameLineAsHeader: Bool
        /// True when the value continues onto another line with a trailing backslash.
        public let continued: Bool

        public var fullKey: String { [section, subsection, key].compactMap { $0 }.joined(separator: ".") }
    }

    public struct Parsed: Sendable {
        public let entries: [Entry]
        public let hadByteOrderMark: Bool
        /// Lines git would reject. Git refuses to run with a broken config, but a broken file is still suspicious.
        public let errorLines: [Int]
    }

    // MARK: - Parsing (follows git's config.c grammar)

    public static func parse(_ input: String) -> Parsed {
        var text = Substring(input)
        let bom = text.hasPrefix("\u{FEFF}")
        if bom { text = text.dropFirst() }
        // One Character per Unicode scalar. Swift would otherwise treat "\r\n", or a letter followed by a
        // combining mark, as a single Character, so a CRLF comment would swallow the line after it
        // while git (which reads bytes) sees two lines.
        let chars = text.unicodeScalars.map(Character.init)
        var i = 0
        var line = 1
        var section = ""
        var subsection: String?
        var entries: [Entry] = []
        var errors: [Int] = []
        var headerLine = -1

        func peek() -> Character? { i < chars.count ? chars[i] : nil }
        func skipToEOL() {
            while let c = peek(), c != "\n" { i += 1 }
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\n" { line += 1; i += 1; continue }
            if c == " " || c == "\t" || c == "\r" { i += 1; continue }
            if c == "#" || c == ";" { skipToEOL(); continue }

            if c == "[" {
                // Section header.
                i += 1
                var name = ""
                while let ch = peek(), ch.isLetter || ch.isNumber || ch == "-" || ch == "." { name.append(ch); i += 1 }
                while let ch = peek(), ch == " " || ch == "\t" { i += 1 }
                var sub: String?
                if peek() == "\"" {
                    i += 1
                    var s = ""
                    var closed = false
                    while let ch = peek(), ch != "\n" {
                        i += 1
                        if ch == "\\" { if let next = peek(), next != "\n" { s.append(next); i += 1 }; continue }
                        if ch == "\"" { closed = true; break }
                        s.append(ch)
                    }
                    if !closed { errors.append(line) }
                    sub = s
                }
                if peek() == "]" {
                    i += 1
                } else {
                    errors.append(line)
                    skipToEOL()
                    continue
                }
                if sub == nil, let dot = name.firstIndex(of: ".") {
                    // Deprecated [section.subsection] form.
                    sub = String(name[name.index(after: dot)...])
                    name = String(name[..<dot])
                }
                section = name.lowercased()
                subsection = sub
                headerLine = line
                continue   // git keeps parsing the rest of the line: "[core] hooksPath = x" is valid
            }

            // Key.
            guard c.isLetter else { errors.append(line); skipToEOL(); continue }
            let startLine = line
            var key = ""
            while let ch = peek(), ch.isLetter || ch.isNumber || ch == "-" { key.append(ch); i += 1 }
            while let ch = peek(), ch == " " || ch == "\t" { i += 1 }

            var value = "true"
            var continued = false
            if peek() == "=" {
                i += 1
                while let ch = peek(), ch == " " || ch == "\t" { i += 1 }
                var v = ""
                var inQuotes = false
                var pendingSpace = ""
                loop: while let ch = peek() {
                    switch ch {
                    case "\n":
                        if inQuotes { errors.append(line) }
                        break loop
                    case "\\":
                        i += 1
                        guard let next = peek() else { break loop }
                        i += 1
                        switch next {
                        case "\n": continued = true; line += 1     // continuation
                        case "n": v += pendingSpace + "\n"; pendingSpace = ""
                        case "t": v += pendingSpace + "\t"; pendingSpace = ""
                        case "b": if !v.isEmpty { v.removeLast() }
                        case "\\", "\"": v += pendingSpace + String(next); pendingSpace = ""
                        default: errors.append(line)
                        }
                    case "\"":
                        i += 1
                        inQuotes.toggle()
                    case " ", "\t":
                        i += 1
                        if inQuotes { v.append(ch) } else { pendingSpace.append(ch) }
                    case "#", ";":
                        if inQuotes { v.append(ch); i += 1 } else { skipToEOL(); break loop }
                    case "\r":
                        i += 1
                    default:
                        v += pendingSpace + String(ch)
                        pendingSpace = ""
                        i += 1
                    }
                }
                value = v
            } else if let ch = peek(), ch != "\n", ch != "#", ch != ";" {
                errors.append(line)
                skipToEOL()
                continue
            }

            entries.append(Entry(line: startLine, section: section, subsection: subsection, key: key.lowercased(),
                                 value: value, sameLineAsHeader: startLine == headerLine, continued: continued))
        }
        return Parsed(entries: entries, hadByteOrderMark: bom, errorLines: errors)
    }

    // MARK: - Safe list

    private static let boolWords: Set<String> = ["true", "false", "yes", "no", "on", "off", "1", "0"]

    private static func isWord(_ v: String) -> Bool {
        !v.isEmpty && v.count <= 64 && v.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }

    private static func isPlain(_ v: String) -> Bool {
        !v.isEmpty && v.count <= 4096 && !v.hasPrefix("-")
            && v.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
    }

    /// A remote or submodule URL that cannot run a program.
    public static func isSafeURL(_ v: String) -> Bool {
        guard isPlain(v), !v.contains(" "), !v.contains("::") else { return false }
        let lower = v.lowercased()
        for scheme in ["https://", "http://", "git://", "ssh://", "git+ssh://", "ssh+git://", "file://"] where lower.hasPrefix(scheme) {
            // ssh://-oProxyCommand=… style option injection.
            let rest = v.dropFirst(scheme.count)
            let host = rest.split(separator: "@").last ?? rest[...]
            return !rest.hasPrefix("-") && !host.hasPrefix("-")
        }
        if v.hasPrefix("./") || v.hasPrefix("../") || v.hasPrefix("/") { return true }
        // scp-like: user@host:path or host:path
        return v.range(of: #"^[A-Za-z0-9._~+-]+@[A-Za-z0-9.-]+:[^\s]+$|^[A-Za-z0-9][A-Za-z0-9.-]*:[^/\s][^\s]*$"#,
                       options: .regularExpression) != nil
    }

    private static func isRefspec(_ v: String) -> Bool {
        isPlain(v) || v.hasPrefix("+") && isPlain(String(v.dropFirst()))
    }

    /// Where a config lives, so path settings can be checked against the project.
    public struct Context: Sendable {
        public let gitDir: URL
        public let root: URL
        public init(gitDir: URL, root: URL) { self.gitDir = gitDir; self.root = root }
    }

    /// As `isSafe(_:)`, but a relative core.worktree that climbs with `..` is allowed when it still
    /// lands inside the project (submodule git folders use `../../../lib`). A worktree outside the
    /// project lets checkout and reset write files anywhere — for example a new ~/.zshrc.
    public static func isSafe(_ e: Entry, context: Context?) -> Bool {
        guard e.section == "core", e.key == "worktree", e.subsection == nil else { return isSafe(e) }
        let v = e.value
        guard isPlain(v), !v.hasPrefix("/"), !v.hasPrefix("~"), !v.contains("$") else { return false }
        guard v.split(separator: "/").contains("..") else { return true }
        guard let context else { return false }
        let resolved = comparablePath(context.gitDir.appendingPathComponent(v).standardizedFileURL)
        let root = comparablePath(context.root)
        return resolved == root || resolved.hasPrefix(root + "/")
    }

    /// Whether an entry may be carried into the rebuilt config. Everything else is dropped.
    public static func isSafe(_ e: Entry) -> Bool {
        let v = e.value
        switch (e.section, e.key, e.subsection != nil) {
        case ("core", "repositoryformatversion", false): return v.allSatisfy(\.isNumber) && !v.isEmpty
        case ("core", "filemode", false), ("core", "bare", false), ("core", "logallrefupdates", false),
             ("core", "ignorecase", false), ("core", "precomposeunicode", false), ("core", "symlinks", false),
             ("core", "autocrlf", false), ("core", "safecrlf", false), ("core", "eol", false),
             ("core", "quotepath", false), ("core", "checkstat", false), ("core", "trustctime", false):
            return isWord(v)
        case ("core", "worktree", false):
            // Without knowing where the git folder is, only paths that cannot climb out are safe.
            return isPlain(v) && !v.hasPrefix("/") && !v.hasPrefix("~") && !v.contains("$")
                && !v.split(separator: "/").contains("..")
        case ("extensions", "objectformat", false), ("extensions", "refstorage", false):
            return isWord(v)
        case ("remote", "url", true), ("remote", "pushurl", true):
            return isSafeURL(v)
        case ("remote", "fetch", true), ("remote", "push", true):
            return isRefspec(v)
        case ("remote", "tagopt", true):
            return v == "--tags" || v == "--no-tags"
        case ("remote", "mirror", true), ("remote", "prune", true), ("remote", "prunetags", true),
             ("remote", "skipdefaultupdate", true), ("remote", "skipfetchall", true):
            return boolWords.contains(v.lowercased())
        case ("branch", "remote", true), ("branch", "pushremote", true):
            return isWord(v)
        case ("branch", "merge", true):
            return isRefspec(v)
        case ("branch", "rebase", true):
            return isWord(v)
        case ("submodule", "url", true):
            return isSafeURL(v)
        case ("submodule", "active", true):
            return boolWords.contains(v.lowercased())
        case ("submodule", "update", true):
            return ["checkout", "rebase", "merge", "none"].contains(v)
        case ("submodule", "branch", true), ("submodule", "path", true):
            return isPlain(v)
        default:
            return false
        }
    }

    // MARK: - Explaining dropped settings

    private static let harmlessEditors: Set<String> = [
        "less", "less -r", "less -fr", "less -frx", "more", "cat", "vim", "vi", "nvim", "nano", "emacs",
        "code --wait", "code -w", "subl -w", "subl -n -w", "mate -w", "bbedit -w", "zed --wait",
    ]
    private static let builtinCredentialHelpers: Set<String> = ["", "osxkeychain", "cache", "store", "manager", "manager-core", "libsecret"]

    /// A title, explanation and severity for a setting that will be dropped.
    public static func explain(_ e: Entry) -> (title: String, detail: String, severity: RiskLevel) {
        let value = e.value.lowercased()
        switch (e.section, e.key) {
        case ("core", "hookspath"):
            return (loc("core.hooksPath redirects git hooks to \(e.value)"),
                    loc("Git runs hooks from this folder instead of .git/hooks. It has no reason to arrive inside a download, and is a known way to hide hooks."), .high)
        case ("core", "fsmonitor") where !boolWords.contains(value):
            return (loc("core.fsmonitor runs a command on almost every git command"),
                    loc("Git runs this command whenever it checks for changes — status, diff, commit and more."), .high)
        case ("core", "sshcommand"), ("core", "gitproxy"), ("core", "askpass"):
            return (loc("\(e.fullKey) runs a command when git connects to a server"), loc("Runs on every fetch, pull and push."), .high)
        case ("core", "pager"), ("core", "editor"), ("sequence", "editor"):
            return (loc("\(e.fullKey) replaces your pager or editor"),
                    loc("Git runs this when it shows output or asks for a message."), harmlessEditors.contains(value) ? .info : .caution)
        case ("diff", "external"):
            return (loc("diff.external runs a command on every git diff"), loc("Runs whenever you look at changes."), .high)
        case ("credential", "helper"):
            return (loc("credential.helper receives your git passwords"),
                    loc("Git passes usernames, passwords and tokens to this program."), builtinCredentialHelpers.contains(value) ? .info : .high)
        case ("filter", "clean"), ("filter", "smudge"), ("filter", "process"):
            return (loc("\(e.fullKey) runs a command on checkout and add"), loc("Filter drivers run for files matched in .gitattributes."), .high)
        case ("diff", "textconv"), ("diff", "command"), ("merge", "driver"):
            return (loc("\(e.fullKey) runs a command on diff or merge"), loc("Runs for files matched in .gitattributes."), .caution)
        case ("remote", "uploadpack"), ("remote", "receivepack"), ("remote", "vcs"):
            return (loc("\(e.fullKey) runs a command on fetch or push"), loc("Runs when talking to this remote."), .high)
        case ("remote", "url"), ("remote", "pushurl"), ("submodule", "url"):
            return (loc("\(e.fullKey) is not a plain URL"),
                    loc("URLs using ext:: or another transport helper, or starting with a dash, can run programs."), .high)
        case ("alias", _):
            return (loc("alias.\(e.key) defines git \(e.key)"),
                    e.value.hasPrefix("!") ? loc("Typing git \(e.key) runs this shell command.") : loc("An alias for another git command."),
                    e.value.hasPrefix("!") ? .caution : .info)
        case ("include", "path"), ("includeif", "path"):
            return (loc("\(e.fullKey) loads settings from \(e.value)"), loc("The included file can contain any setting, including the ones above."), .high)
        case ("core", "worktree"):
            return (loc("core.worktree points outside the project"),
                    loc("Moves git's working folder. Checkout, reset and stash would then write files there — outside the project, for example a new ~/.zshrc that runs every time you open Terminal."), .critical)
        case ("extensions", "worktreeconfig"):
            return (loc("extensions.worktreeConfig turns on config.worktree files"),
                    loc("Lets settings hide in config.worktree, which many scanners never read."), .high)
        case ("gpg", _) where e.key.hasSuffix("program"):
            return (loc("\(e.fullKey) replaces the signing program"), loc("Runs when commits are signed or verified."), .caution)
        case ("submodule", "update"):
            return ("\(e.fullKey) = \(e.value)", loc("A ! value runs a shell command on git submodule update."), .high)
        case ("hook", "command"):
            return (loc("\(e.fullKey) defines a git hook in the config"),
                    loc("Newer git runs this command on the event named in the matching hook.<name>.event setting, as if it were a file in .git/hooks."), .high)
        case ("gc", "recentobjectshook"):
            return (loc("gc.recentObjectsHook runs a command during garbage collection"),
                    loc("Git collects garbage by itself after commits and fetches, and runs this command when it does."), .high)
        case ("pager", _):
            return (loc("\(e.fullKey) runs a command as the pager for git \(e.key)"),
                    loc("Git runs this whenever it shows the output of that command, for example git log or git diff."),
                    harmlessEditors.contains(value) || boolWords.contains(value) ? .info : .high)
        case ("interactive", "difffilter"), ("core", "alternaterefscommand"):
            return (loc("\(e.fullKey) runs a command"), loc("Git runs it during ordinary commands (git add -p, fetch or push)."), .caution)
        case ("protocol", _), ("http", _), ("url", _):
            return (loc("\(e.fullKey) changes how git connects"), loc("Can redirect fetches or allow dangerous transports."), .caution)
        case ("core", _):
            return (loc("\(e.fullKey) is not on the safe list"), loc("Dropped because it is not needed for a read-only review."), .info)
        default:
            return (loc("\(e.fullKey) is not on the safe list"), loc("Dropped because it is not needed for a read-only review."), .info)
        }
    }

    // MARK: - Rebuilding

    /// A new config holding only safe entries, in plain form. `isBare` fills in core.bare if missing.
    public static func rebuild(from parsed: Parsed?, isBare: Bool, context: Context? = nil) -> String {
        let safe = (parsed?.entries ?? []).filter { isSafe($0, context: context) }
        var groups: [(section: String, subsection: String?, entries: [Entry])] = []
        for entry in safe {
            if let index = groups.firstIndex(where: { $0.section == entry.section && $0.subsection == entry.subsection }) {
                groups[index].entries.append(entry)
            } else {
                groups.append((entry.section, entry.subsection, [entry]))
            }
        }
        // Make sure the essentials exist so git still opens the repository.
        if !groups.contains(where: { $0.section == "core" && $0.subsection == nil }) {
            groups.insert(("core", nil, []), at: 0)
        }
        let coreIndex = groups.firstIndex { $0.section == "core" && $0.subsection == nil }!
        let coreKeys = Set(groups[coreIndex].entries.map(\.key))
        var defaults: [Entry] = []
        if !coreKeys.contains("repositoryformatversion") {
            defaults.append(Entry(line: 0, section: "core", subsection: nil, key: "repositoryformatversion", value: "0", sameLineAsHeader: false, continued: false))
        }
        if !coreKeys.contains("bare") {
            defaults.append(Entry(line: 0, section: "core", subsection: nil, key: "bare", value: isBare ? "true" : "false", sameLineAsHeader: false, continued: false))
        }
        groups[coreIndex].entries.insert(contentsOf: defaults, at: 0)

        var out = "# Rebuilt by GitStrip: only settings that cannot run programs were kept.\n"
        for group in groups {
            if let sub = group.subsection {
                out += "[\(group.section) \"\(escape(sub))\"]\n"
            } else {
                out += "[\(group.section)]\n"
            }
            for entry in group.entries {
                out += "\t\(entry.key) = \(formatValue(entry.value))\n"
            }
        }
        return out
    }

    /// Writes a value bare when that is unambiguous, otherwise quoted and escaped.
    static func formatValue(_ v: String) -> String {
        let plain = !v.isEmpty && v.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F && !"\"\\#;".unicodeScalars.contains($0) }
        return plain ? v : "\"" + escape(v).replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
