import Foundation

/// Pattern rules that flag the kinds of things malicious hooks do.
/// They are deliberately broad: a match means "look at this line", not proof.
public enum Heuristics {
    struct Rule {
        let id: String
        let title: String
        let detail: String
        let severity: RiskLevel
        let patterns: [NSRegularExpression]
    }

    private static func rx(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    static let rules: [Rule] = [
        Rule(id: "pipe-to-shell",
             title: loc("Downloads code and runs it straight away"),
             detail: loc("Fetches something from the internet and pipes it into a shell or interpreter. Whatever the server sends is run with your permissions, and it can change at any time."),
             severity: .critical,
             patterns: [
                rx(#"(curl|wget|fetch)\b[^\n]*\|\s*(sudo\s+)?(ba|z|k|da|fi)?sh\b"#),
                rx(#"(curl|wget)\b[^\n]*\|\s*(python3?|node|perl|ruby|osascript)\b"#),
                rx(#"(ba|z)?sh\s+-c\s+["']?\$\((curl|wget)"#),
                rx(#"\b(iex|invoke-expression)\b"#),
                rx(#"(curl|wget)\b[^\n]*-o\s*\S+\s*(&&|;)\s*(ba|z)?sh\b"#),
             ]),
        Rule(id: "decode-and-run",
             title: loc("Decodes hidden code and runs it"),
             detail: loc("Turns an encoded blob back into code and runs it immediately, so the real instructions never appear in the file."),
             severity: .critical,
             patterns: [
                rx(#"(base64|b64)\s+(-d|--decode|-D)\b[^\n]*\|\s*(sudo\s+)?(ba|z|k|da)?sh\b"#),
                rx(#"\beval\b[^\n]{0,200}?(base64|b64decode|atob|buffer\.from)"#),
                // node -e / python -c given decoded code. The flag must stand alone (not "t[n]-e[n]" in
                // minified code), and the decoding must follow closely, not anywhere on a one-line bundle.
                rx(#"(^|[\s'"`\[(,])-(e|c)['"`]?[\s,\]]+[^\n]{0,300}?(buffer\.from\([^)]*base64|b64decode)"#),
                rx(#"\bexec\s*\(\s*(base64|codecs|zlib|marshal)"#),
             ]),
        Rule(id: "credentials",
             title: loc("Touches passwords, keys or crypto wallets"),
             detail: loc("Refers to places where secrets live: SSH keys, cloud credentials, the macOS keychain, browser password stores or crypto wallet extensions. Stealing these is the main goal of fake-interview malware."),
             severity: .critical,
             patterns: [
                rx(#"\.ssh/|\bid_(rsa|ed25519|ecdsa)\b"#),
                rx(#"\.aws/credentials|\.config/gcloud|\.kube/config|\.azure/|\.docker/config\.json"#),
                rx(#"\.git-credentials|\.pypirc|\.netrc"#),
                // .npmrc is named by many tools (ignore and deny lists); stealers read the one in your home folder.
                rx(#"(~[/\\]|\$\{?home\}?[/\\]|%userprofile%[/\\]|homedir\(\)[^\n]{0,40}?['"`/\\])\.npmrc\b"#),
                rx(#"keychains?\b|\bsecurity\s+(find|dump)-"#),
                // Chrome's "Login Data", "Local State" and "Web Data" files: only as a quoted name or a path
                // segment, as stealers write them, not the same words in a comment ("// Local state").
                rx(#"["'`/\\](login data|local state|web data)["'`]"#),
                rx(#"cookies\.sqlite|key4\.db|logins\.json"#),
                rx(#"application support/(google/chrome|bravesoftware|microsoft edge|firefox|com\.operasoftware)"#),
                // Wallet browser extensions by ID (MetaMask, Phantom, Coinbase Wallet) and desktop wallets' data folders.
                rx(#"nkbihfbeogaeaoehlefnkodbefgpgknn|bfnaelmomeimhlpmgjnjophhpkkoljpa|hnfanknocfeofbddgcijnmhnfnkdnaad"#),
                rx(#"local extension settings|exodus[/\\]exodus\.wallet|electrum[/\\]wallets"#),
             ]),
        // Wallet names on their own also appear in ordinary libraries (Leaflet checks for the PhantomJS
        // browser) and in every web3 front end, so they count as one high signal, not proof.
        Rule(id: "crypto-wallets",
             title: loc("Mentions crypto wallets"),
             detail: loc("Names crypto wallets (MetaMask, Phantom, Exodus, Solana…). Stealers look for these, but so do legitimate web3 apps and some libraries, so on its own this is not proof."),
             severity: .high,
             patterns: [
                rx(#"\b(metamask|phantom|exodus|electrum|atomic wallet|coinbase wallet|trust wallet|solana|keystore)\b"#),
                rx(#"\bwallet\b"#),
             ]),
        Rule(id: "persistence",
             title: loc("Tries to keep running after reboot"),
             detail: loc("Writes to Launch Agents, cron, login items or your shell start-up files, so it keeps running even after the project is deleted."),
             severity: .critical,
             patterns: [
                rx(#"launchagents|launchdaemons|\blaunchctl\b"#),
                rx(#"\bcrontab\b|/etc/cron"#),
                rx(#"\.(bash|zsh)rc\b|\.(bash_|z)?profile\b|\.zshenv\b"#),
                rx(#"login ?items|\bsystemctl\b|/etc/rc\.local"#),
             ]),
        Rule(id: "gatekeeper",
             title: loc("Switches off macOS security checks"),
             detail: loc("Removes the quarantine flag or disables Gatekeeper so that downloaded programs run without the usual warning."),
             severity: .critical,
             patterns: [
                rx(#"xattr\s+(-[a-z]+\s+)*-?[a-z]*[dc][a-z]*\s+(com\.apple\.quarantine)?"#),
                rx(#"com\.apple\.quarantine"#),
                rx(#"spctl\s+--(master-disable|global-disable|add)"#),
                rx(#"csrutil\s+disable|tccutil\s+reset"#),
             ]),
        Rule(id: "destructive",
             title: loc("Deletes files on a large scale"),
             detail: loc("Removes your home folder, the whole disk or the project history."),
             severity: .critical,
             patterns: [
                rx(#"rm\s+-[a-z]*r[a-z]*f?\s+(~|/|\$home|"\$home")(\s|/|"|$)"#),
                rx(#"rm\s+-[a-z]*f[a-z]*r[a-z]*\s+(~|/|\$home)(\s|/|"|$)"#),
             ]),
        Rule(id: "network",
             title: loc("Talks to the internet"),
             detail: loc("Makes network requests. A git hook has no ordinary reason to download or upload anything."),
             severity: .high,
             patterns: [
                rx(#"\b(curl|wget|nc|ncat|socat)\b"#),
                rx(#"invoke-webrequest|downloadstring|xmlhttprequest|\bfetch\s*\("#),
                rx(#"require\s*\(\s*['"](node:)?(https?|net|dgram|axios|request)['"]\s*\)|from\s+['"](node:)?(https?|net)['"]"#),
                // Calls, not the bare names: "Axios is used for HTTP requests" in a README or CLAUDE.md is not code.
                rx(#"\bhttps?\.(get|request)\s*\(|\baxios(\.(get|post|put|request|create))?\s*\(|\burllib\d?\.(request|urlopen)|\burlopen\s*\(|\brequests\.(get|post)\b|\bsocket\.socket\b"#),
                rx(#"/dev/(tcp|udp)/"#),
             ]),
        Rule(id: "raw-ip",
             title: loc("Contacts a server by bare IP address"),
             detail: loc("Uses a numeric IP address instead of a domain name, which is typical of throwaway malware servers."),
             severity: .high,
             // Not this computer (127.x, 0.0.0.0) or a private network (10.x, 172.16–31.x, 192.168.x):
             // dev servers and debug settings use those, and a remote malware server cannot. Cloud
             // metadata (169.254.169.254), which hands out credentials, is still matched.
             patterns: [rx(#"\b(https?|ftp|tcp|wss?)://(?!(127\.|0\.0\.0\.0|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.))\d{1,3}(\.\d{1,3}){3}"#),
                        rx(#"['"](?!(127\.|0\.0\.0\.0|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.))\d{1,3}(\.\d{1,3}){3}['"]\s*[,:]\s*\d{2,5}"#)]),
        Rule(id: "obfuscation",
             title: loc("Hides what it does (encoding or obfuscation)"),
             detail: loc("Decodes base64, hex or character codes at run time. Legitimate hooks are written in plain text; hiding the code is a strong warning sign."),
             severity: .high,
             patterns: [
                rx(#"base64\s+(-d|--decode|-D)\b|\bb64decode\b|\batob\s*\("#),
                rx(#"buffer\.from\s*\([^)]*['"](base64|hex)['"]"#),
                rx(#"fromcharcode|\bunescape\s*\(|\bcodecs\.decode\b|\bzlib\.decompress\b"#),
                rx(#"(\\x[0-9a-f]{2}){8,}"#),
                rx(#"openssl\s+(enc\s+)?-?[a-z0-9-]*\s*-d\b|\bxxd\s+-r\b|\|\s*rev\s*\|"#),
                rx(#"[A-Za-z0-9+/]{160,}={0,2}"#),
             ]),
        Rule(id: "dynamic-exec",
             title: loc("Runs code it builds or receives at run time"),
             detail: loc("Uses eval, child processes or one-line interpreters to run code that is not visible in the hook itself."),
             severity: .high,
             patterns: [
                rx(#"\beval\b|\bnew\s+function\s*\("#),
                rx(#"child_process|\bexecsync\b|\bspawnsync\b|\bspawn\s*\(|\bexec\s*\(|\bexecfile\s*\("#),
                rx(#"\bos\.system\b|\bsubprocess\b|\bos\.popen\b|\bpty\.spawn\b"#),
                rx(#"\bnode\s+-e\b|\bpython3?\s+-c\b|\bperl\s+-e\b|\bruby\s+-e\b|\bosascript\b"#),
             ]),
        Rule(id: "background",
             title: loc("Keeps running in the background"),
             detail: loc("Detaches from the git command so it can carry on after git finishes, out of sight."),
             severity: .high,
             patterns: [
                rx(#"\bnohup\b|\bdisown\b|\bsetsid\b|\bscreen\s+-d|\btmux\s+new\s+-d"#),
                rx(#"detached\s*:\s*true|\.unref\s*\(\s*\)"#),
                rx(#">\s*/dev/null\s+2>&1\s*&|&>\s*/dev/null\s*&"#),
             ]),
        Rule(id: "drop-and-run",
             title: loc("Writes a file and makes it executable"),
             detail: loc("Creates files in hidden or temporary folders and marks them as runnable — a common way to drop a second-stage program."),
             severity: .high,
             patterns: [
                rx(#"\bchmod\s+(\+x|[ugoa]*\+[rwx]*x|[0-7]?[0-7][1357][0-7]|[0-7]?[0-7][0-7][1357])\b"#),
                rx(#"/tmp/\.|/var/tmp/|\$tmpdir|\bmktemp\b|os\.tmpdir\s*\(|tempfile\."#),
                rx(#"writefilesync|\bwritefile\s*\(|open\([^)]*['"]wb?['"]\)"#),
             ]),
        Rule(id: "secrets-env",
             title: loc("Reads tokens from your environment"),
             detail: loc("Reads environment variables, where API tokens and cloud keys are often kept."),
             severity: .high,
             patterns: [
                rx(#"\bprintenv\b|\benv\s*\||process\.env\b|os\.environ\b"#),
                rx(#"(github|gh|npm|aws_secret|openai|anthropic|slack)_?(access_)?(token|key)"#),
             ]),
        Rule(id: "privilege",
             title: loc("Asks for administrator rights"),
             detail: loc("Runs commands with sudo or asks for your password."),
             severity: .high,
             patterns: [rx(#"\bsudo\b|with administrator privileges"#)]),
        Rule(id: "anti-forensics",
             title: loc("Covers its tracks"),
             detail: loc("Deletes itself, clears shell history or hides output, so you are less likely to notice it ran."),
             severity: .high,
             patterns: [
                rx(#"rm\s+-f\s+["']?\$0|unlinksync\s*\(\s*__filename|os\.remove\(\s*__file__"#),
                rx(#"history\s+-c|unset\s+histfile|\.(bash|zsh)_history"#),
             ]),
        Rule(id: "enables-hooks",
             title: loc("Switches git hooks on from a folder in the project"),
             detail: loc("Sets core.hooksPath, so files in an ordinary project folder (possibly from another branch) become live git hooks. This is how hooks that git never copies can be armed after you clone or install."),
             severity: .high,
             patterns: [rx(#"core\.hookspath|config\s+(--\w+\s+)*hookspath"#)]),
        Rule(id: "hook-manager",
             title: loc("Uses a git hook manager"),
             detail: loc("Husky, lefthook, simple-git-hooks and pre-commit install git hooks automatically. They are legitimate tools, but whatever hooks they install will run on your git commands."),
             severity: .caution,
             patterns: [rx(#"\bhusky\b|simple-git-hooks|\blefthook\b|\bpre-commit\s+install\b|\byorkie\b"#)]),
        Rule(id: "starts-programs",
             title: loc("Configures programs to start automatically"),
             detail: loc("Defines commands, hooks or MCP servers that an editor or AI assistant starts for you, or a task that runs when the folder opens."),
             severity: .high,
             patterns: [
                rx(#""runOn"\s*:\s*"folderOpen""#),
                rx(#""(mcpServers|servers)"\s*:\s*\{"#),
                rx(#""hooks"\s*:\s*\{|"(PreToolUse|PostToolUse|SessionStart|UserPromptSubmit|Stop)"\s*:"#),
                rx(#""(initializeCommand|onCreateCommand|updateContentCommand|postCreateCommand|postStartCommand|postAttachCommand)"\s*:"#),
                rx(#"<component name="(ProjectStartupConfigurable|ProjectStartupSharedConfiguration)"|<option name="startOnOpen|BeforeRunTask|ExternalTools"#),
             ]),
        Rule(id: "tool-path-override",
             title: loc("Points a tool at a different program"),
             detail: loc("Settings that replace the git, shell, interpreter or package-manager binary an editor or tool runs, or load JavaScript on every package-manager command."),
             severity: .high,
             patterns: [
                rx(#""(git\.path|terminal\.integrated\.(shell|shellArgs|profiles|automationProfile|env)[^"]*|[a-z0-9.]*(executablePath|interpreterPath|pythonPath|nodePath|runtimeExecutable|serverPath))"\s*:"#),
                rx(#"^\s*yarnPath\s*:|^\s*yarn-path\s"#),
                rx(#"^\s*(script-shell|node-options|shell|onload-script|init-module)\s*="#),
                rx(#"^\s*registry\s*=\s*https?://(?!registry\.npmjs\.org|registry\.yarnpkg\.com)"#),
             ]),
        Rule(id: "package-install",
             title: loc("Installs packages"),
             detail: loc("Installs software from a package registry when the hook runs, which can pull in anything."),
             severity: .caution,
             patterns: [rx(#"\bnpm\s+(i|install|exec)\b|\bnpx\s+(-y|--yes)\b|\bpip3?\s+install\b|\bbrew\s+install\b|\bgem\s+install\b"#)]),
        Rule(id: "recon",
             title: loc("Collects information about your computer"),
             detail: loc("Reads your user name, host name or system details — often the first thing malware sends home."),
             severity: .caution,
             patterns: [
                rx(#"\bwhoami\b|\bhostname\b|\buname\s+-a\b|\bsw_vers\b|\bsystem_profiler\b|\bifconfig\b|\bioreg\b"#),
                rx(#"os\.(userinfo|homedir|hostname|platform|networkinterfaces)\s*\(|platform\.(node|uname)\s*\(|getpass\.getuser"#),
             ]),
    ]

    /// Each rule's patterns, compiled again with `^` and `$` matching at line breaks, for searching
    /// many lines at once.
    static let blockPatterns: [[NSRegularExpression]] = rules.map { rule in
        rule.patterns.map { try! NSRegularExpression(pattern: $0.pattern, options: $0.options.union(.anchorsMatchLines)) }
    }

    /// How much text is searched at once. Bounded so a pattern that backtracks can't cost more on a
    /// large file than on a few lines of it.
    static let blockSize = 32 * 1024

    /// Runs every rule over the text, line by line.
    ///
    /// A rule matches a line exactly as `analyseLineByLine` decides it. To get there quickly, each
    /// pattern first searches whole blocks of lines in one pass; only lines a block match touches are
    /// then checked on their own. Any match within a single line is also a match in the block, at the
    /// same place or covered by an earlier one, so no line that would match is passed over. Running
    /// every pattern on every line separately made a folder with tens of thousands of flagged files
    /// take most of half an hour.
    /// - Parameter minimumSeverity: only rules at least this severe are tried (large files are checked
    ///   for critical patterns only).
    public static func analyse(_ text: String, hiddenCharacterLines: [Int] = [], minimumSeverity: RiskLevel? = nil) -> [Indicator] {
        let lines = text.components(separatedBy: "\n")
        // Blocks of whole lines, each one NSString, with where each of its lines starts (UTF-16).
        struct Block { let text: NSString; let firstLine: Int; let starts: [Int] }
        var blocks: [Block] = []
        var index = 0
        while index < lines.count {
            var starts: [Int] = []
            var length = 0
            var end = index
            while end < lines.count && (end == index || length + lines[end].utf16.count + 1 <= blockSize) {
                starts.append(length)
                length += lines[end].utf16.count + 1
                end += 1
            }
            blocks.append(Block(text: NSString(string: lines[index..<end].joined(separator: "\n")), firstLine: index, starts: starts))
            index = end
        }
        var lineStrings: [Int: NSString] = [:]
        func line(_ i: Int) -> NSString {
            if let cached = lineStrings[i] { return cached }
            let made = NSString(string: lines[i])
            lineStrings[i] = made
            return made
        }

        var indicators: [Indicator] = []
        for (ruleIndex, rule) in rules.enumerated() where minimumSeverity.map({ rule.severity >= $0 }) ?? true {
            var candidates = Set<Int>()
            for block in blocks {
                let full = NSRange(location: 0, length: block.text.length)
                for pattern in blockPatterns[ruleIndex] {
                    pattern.enumerateMatches(in: block.text as String, range: full) { match, _, _ in
                        guard let r = match?.range, r.location != NSNotFound else { return }
                        // Every line the match touches.
                        let first = Self.lineIndex(of: r.location, in: block.starts)
                        let last = Self.lineIndex(of: r.location + max(r.length - 1, 0), in: block.starts)
                        for i in first...last { candidates.insert(block.firstLine + i) }
                    }
                }
            }
            var matched: [Int] = []
            for i in candidates.sorted() where !lines[i].isEmpty {
                let text = line(i)
                let range = NSRange(location: 0, length: text.length)
                if rule.patterns.contains(where: { $0.firstMatch(in: text as String, range: range) != nil }) {
                    matched.append(i + 1)
                    if matched.count >= 500 { break }
                }
            }
            if !matched.isEmpty {
                indicators.append(Indicator(ruleID: rule.id, title: rule.title, detail: rule.detail,
                                            severity: rule.severity, lines: matched))
            }
        }
        return finish(indicators, hiddenCharacterLines: hiddenCharacterLines)
    }

    /// The line (index into `starts`) holding a UTF-16 offset.
    private static func lineIndex(of offset: Int, in starts: [Int]) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// The plain version: every pattern on every line. Kept to check `analyse` against.
    static func analyseLineByLine(_ text: String, hiddenCharacterLines: [Int] = [], minimumSeverity: RiskLevel? = nil) -> [Indicator] {
        let lines = text.components(separatedBy: "\n")
        var indicators: [Indicator] = []

        for rule in rules where minimumSeverity.map({ rule.severity >= $0 }) ?? true {
            var matched: [Int] = []
            for (index, line) in lines.enumerated() where !line.isEmpty {
                let range = NSRange(line.startIndex..., in: line)
                if rule.patterns.contains(where: { $0.firstMatch(in: line, range: range) != nil }) {
                    matched.append(index + 1)
                    if matched.count >= 500 { break }
                }
            }
            if !matched.isEmpty {
                indicators.append(Indicator(ruleID: rule.id, title: rule.title, detail: rule.detail,
                                            severity: rule.severity, lines: matched))
            }
        }
        return finish(indicators, hiddenCharacterLines: hiddenCharacterLines)
    }

    private static func finish(_ found: [Indicator], hiddenCharacterLines: [Int]) -> [Indicator] {
        var indicators = found
        if !hiddenCharacterLines.isEmpty {
            indicators.append(Indicator(
                ruleID: "hidden-characters",
                title: loc("Contains invisible or direction-changing characters"),
                detail: loc("Characters that are invisible in most editors, or that reverse the direction of text, can make code look different from what actually runs. They are shown here as ⟦U+XXXX⟧ markers."),
                severity: .high,
                lines: hiddenCharacterLines))
        }

        return indicators.sorted { ($0.severity, $1.lines.count) > ($1.severity, $0.lines.count) }
    }

    /// Combines a baseline with what the rules found.
    public static func risk(baseline: RiskLevel, indicators: [Indicator], isBinary: Bool) -> RiskLevel {
        var level = max(baseline, indicators.map(\.severity).max() ?? .info)
        if isBinary { level = .critical }
        if indicators.filter({ $0.severity >= .high }).count >= 3 { level = .critical }
        return level
    }
}
