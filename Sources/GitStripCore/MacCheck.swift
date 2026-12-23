import Foundation

/// A read-only look for traces of the malware families used in fake-interview scams (BeaverTail,
/// InvisibleFerret, GolangGhost, FrostyFerret / FlexibleFerret and the malicious VS Code task trick).
/// It reads files, lists processes and lists network connections; it changes nothing and needs no
/// administrator password. It is not an antivirus: finding nothing does not prove the Mac is clean.
///
/// Every specific indicator comes from published research (see `sources`). Generic checks (launch
/// agents running scripts from temporary folders, shell start-up files that download code) can match
/// legitimate software, so they are reported as "worth a look", never as proof.
public enum MacCheck {
    public enum Level: String, Codable, Sendable, Comparable {
        case info, review, known
        public var label: String {
            switch self {
            case .known: return loc("Known sign of this malware")
            case .review: return loc("Worth a look")
            case .info: return loc("For information")
            }
        }
        private var rank: Int { self == .info ? 0 : self == .review ? 1 : 2 }
        public static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }
    }

    public struct Item: Codable, Sendable, Identifiable, Hashable {
        public var id: String { level.rawValue + title + (path ?? "") }
        public let level: Level
        public let title: String
        public let detail: String
        public let path: String?
    }

    public struct Result: Codable, Sendable {
        public let ranAt: Date
        public let items: [Item]
        public let checks: [String]

        public var worst: Level? { items.map(\.level).max() }
        public var summary: String {
            switch worst {
            case .known: return loc("GitStrip found signs of malware known from fake-interview scams. Treat this Mac as compromised: follow the steps in “Already ran it?”, from another device.")
            case .review: return loc("Nothing known was found, but some items are worth a look. They can belong to ordinary software.")
            default: return loc("No known signs were found. This only looks for traces of the malware families known from fake-interview scams; it cannot prove the Mac is clean.")
            }
        }
    }

    /// Research the indicators come from.
    public static let sources = [
        "Objective-See, BeaverTail on macOS: https://objective-see.org/blog/blog_0x7A.html",
        "eSentire, BeaverTail / InvisibleFerret: https://www.esentire.com/blog/bored-beavertail-invisibleferret-yacht-club-a-lazarus-lure-pt-2",
        "Palo Alto Unit 42, Contagious Interview: https://unit42.paloaltonetworks.com/north-korean-threat-actors-lure-tech-job-seekers-as-fake-recruiters/",
        "Sekoia, ClickFake Interview: https://www.sekoia.com/blog/clickfake-interview-campaign-by-lazarus",
        "SentinelOne, FlexibleFerret: https://www.sentinelone.com/blog/macos-flexibleferret-further-variants-of-dprk-malware-family-unearthed/",
        "Jamf, FlexibleFerret 2025-26: https://www.jamf.com/blog/flexibleferret-malware-continues-to-adapt/",
        "Jamf, VS Code task abuse: https://www.jamf.com/blog/threat-actors-expand-abuse-of-visual-studio-code/",
    ]

    struct KnownPath {
        let path: String
        let family: String
        let level: Level
    }

    static func knownPaths(home: String, tmp: String) -> [KnownPath] {
        [
            KnownPath(path: "\(home)/.n2", family: loc("InvisibleFerret (BeaverTail's second stage): folder holding the backdoor and browser stealer"), level: .known),
            KnownPath(path: "\(home)/.n2/pay", family: loc("InvisibleFerret backdoor"), level: .known),
            KnownPath(path: "\(home)/.n2/bow", family: loc("InvisibleFerret browser-password stealer"), level: .known),
            KnownPath(path: "\(home)/.n2/mlip", family: loc("InvisibleFerret keylogger / clipboard stealer"), level: .known),
            KnownPath(path: "\(home)/.n2/flist", family: loc("InvisibleFerret upload log"), level: .known),
            KnownPath(path: "\(home)/.sysinfo", family: loc("InvisibleFerret loader"), level: .known),
            KnownPath(path: "\(home)/.npl", family: loc("InvisibleFerret loader (earlier name)"), level: .known),
            KnownPath(path: "\(home)/.pyp", family: loc("Portable Python downloaded by BeaverTail"), level: .known),
            KnownPath(path: "/var/tmp/coremedia.sh", family: loc("ClickFake Interview (GolangGhost) installer script"), level: .known),
            KnownPath(path: "/var/tmp/mediadriver.sh", family: loc("ClickFake Interview (GolangGhost) installer script"), level: .known),
            KnownPath(path: "/var/tmp/VCam.zip", family: loc("ClickFake Interview (GolangGhost) payload"), level: .known),
            KnownPath(path: "/var/tmp/VCam-amd.zip", family: loc("ClickFake Interview (GolangGhost) payload"), level: .known),
            KnownPath(path: "/var/tmp/VCam-intel.zip", family: loc("ClickFake Interview (GolangGhost) payload"), level: .known),
            KnownPath(path: "/var/tmp/VCam", family: loc("ClickFake Interview (GolangGhost) unpacked payload"), level: .known),
            KnownPath(path: "/var/tmp/macpatch.sh", family: loc("FlexibleFerret (2025–26) installer script"), level: .known),
            KnownPath(path: "/var/tmp/CDrivers.zip", family: loc("FlexibleFerret (2025–26) payload"), level: .known),
            KnownPath(path: "/var/tmp/CDrivers", family: loc("FlexibleFerret (2025–26) unpacked payload"), level: .known),
            KnownPath(path: "/tmp/versus.app", family: loc("FlexibleFerret dropper"), level: .known),
            KnownPath(path: "\(tmp)/.host", family: loc("FlexibleFerret (2025–26) marker file — a file of this name can occasionally be made by other software"), level: .review),
        ]
    }

    static let knownLaunchAgents: [String: String] = [
        "com.drive.plist": loc("ClickFake Interview (GolangGhost) persistence"),
        "com.zoom.plist": loc("FlexibleFerret persistence pretending to be Zoom (real Zoom uses us.zoom.*)"),
        "com.driver9990as7tpatch.plist": loc("FlexibleFerret (2025–26) persistence"),
    ]

    static let knownApps: [String: String] = [
        "MiroTalk.app": loc("Fake video-call app used to deliver BeaverTail"),
        "DriverPackX.app": loc("FrostyFerret password stealer (ClickFake Interview)"),
        "ChromeUpdateAlert.app": loc("Fake Chrome update (ClickFake Interview)"),
        "RDriverUpdate.app": loc("Fake driver update (ClickFake Interview)"),
        "MediaPatcher.app": loc("FlexibleFerret decoy app"),
        "InstallerAlert.app": loc("FlexibleFerret dropper"),
        "versus.app": loc("FlexibleFerret dropper"),
        "CameraAccess.app": loc("Fake camera-access app (FrostyFerret)"),
        "ChromeUpdate.app": loc("Fake Chrome update (FlexibleFerret)"),
    ]

    /// Strings in a process's command line that point at these families.
    static let processMarkers: [(String, String)] = [
        ("/.n2/", "InvisibleFerret"), ("/.sysinfo", "InvisibleFerret"), ("/.npl", "InvisibleFerret"), ("/.pyp/", loc("BeaverTail's portable Python")),
        ("/var/tmp/VCam", "GolangGhost"), ("coremedia.sh", "GolangGhost"), ("mediadriver.sh", "GolangGhost"),
        ("macpatch.sh", "FlexibleFerret"), ("drivfixer.sh", "FlexibleFerret"), ("/var/tmp/CDrivers", "FlexibleFerret"),
    ]

    /// Ports these families' servers use (from the same research). 8080 is too common to use.
    static let ports: [Int: String] = [1224: loc("BeaverTail / InvisibleFerret payload server"), 2245: loc("InvisibleFerret backdoor"), 8637: loc("InvisibleFerret keylogger upload")]

    static let downloadAndRun = try! NSRegularExpression(
        pattern: #"(curl|wget)[^\n|;]*\|\s*(sudo\s+)?(ba|z)?sh\b|(curl|wget)[^\n|;]*\|\s*(node|python3?|perl|ruby)\b|base64\s+(-d|--decode|-D)[^\n]*\|\s*(ba|z)?sh|eval\s*"?\$\((curl|wget)"#,
        options: [.caseInsensitive])

    public static func run(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result {
        let fm = FileManager.default
        let h = home.path
        let tmp = NSTemporaryDirectory().hasSuffix("/") ? String(NSTemporaryDirectory().dropLast()) : NSTemporaryDirectory()
        var items: [Item] = []
        var checks: [String] = []

        // 1. Files and folders these families leave behind.
        checks.append(loc("Files and folders left by BeaverTail, InvisibleFerret, GolangGhost and FlexibleFerret"))
        for k in knownPaths(home: h, tmp: tmp) where fm.fileExists(atPath: k.path) {
            items.append(Item(level: k.level, title: loc("Found \(k.path)"), detail: k.family, path: k.path))
        }

        // 2. Launch agents and daemons.
        checks.append(loc("Launch agents and daemons (programs macOS starts automatically)"))
        for folder in ["\(h)/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let path = "\(folder)/\(name)"
                if let family = knownLaunchAgents[name] {
                    items.append(Item(level: .known, title: loc("Launch agent \(name)"), detail: family, path: path))
                    continue
                }
                guard let data = fm.contents(atPath: path),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                var command = (plist["ProgramArguments"] as? [String] ?? []).joined(separator: " ")
                if let program = plist["Program"] as? String { command = program + " " + command }
                if let reason = suspiciousCommand(command, home: h) {
                    items.append(Item(level: .review, title: loc("Launch agent \(name) \(reason)"), detail: String(command.prefix(300)), path: path))
                }
            }
        }

        // 3. Fake apps.
        checks.append(loc("Fake apps used in these scams (video-call, camera and update apps)"))
        for folder in ["/Applications", "\(h)/Applications", "\(h)/Downloads", "/tmp"] {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
                if let family = knownApps[name] {
                    items.append(Item(level: .review, title: loc("App \(name) in \(folder)"), detail: loc("\(family). The name alone is not proof: check where it came from."), path: "\(folder)/\(name)"))
                }
            }
        }

        // 4. Shell start-up files.
        checks.append(loc("Shell start-up files (.zshrc, .bash_profile and similar) for lines that download and run code"))
        for name in [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".bashrc", ".bash_profile", ".profile"] {
            let path = "\(h)/\(name)"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let l = String(line)
                if l.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
                let range = NSRange(l.startIndex..., in: l)
                let marker = processMarkers.first { l.contains($0.0) }
                if marker != nil || downloadAndRun.firstMatch(in: l, range: range) != nil {
                    items.append(Item(level: marker != nil ? .known : .review,
                                      title: marker.map { loc("\(name) line \(number + 1) runs \($0.1)") } ?? loc("\(name) line \(number + 1) downloads and runs code"),
                                      detail: String(l.prefix(300)), path: path))
                }
            }
        }

        // 5. Scheduled jobs.
        checks.append(loc("Scheduled jobs (crontab)"))
        let cron = capture("/usr/bin/crontab", ["-l"])
        for line in cron.split(separator: "\n") where !line.hasPrefix("#") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let l = String(line)
            let level: Level = suspiciousCommand(l, home: h) != nil ? .review : .info
            items.append(Item(level: level, title: loc("Scheduled job"), detail: String(l.prefix(300)), path: nil))
        }

        // 6. Running processes.
        checks.append(loc("Running programs"))
        let ps = capture("/bin/ps", ["-axww", "-o", "pid=,command="])
        for line in ps.split(separator: "\n") {
            let l = String(line).trimmingCharacters(in: .whitespaces)
            if l.contains("gitstrip") || l.contains("GitStrip") { continue }
            if let marker = processMarkers.first(where: { l.contains($0.0) }) {
                items.append(Item(level: .known, title: loc("Running program linked to \(marker.1)"), detail: String(l.prefix(300)), path: nil))
            } else if (l.contains("/node ") || l.contains(" node ")) && l.contains(" -e ") && l.count > 4000 {
                items.append(Item(level: .review, title: loc("Node running a very long inline script"),
                                  detail: loc("The malicious VS Code task trick starts node with a large script on the command line. \(String(l.prefix(200)))…"), path: nil))
            }
        }

        // 7. Network connections.
        checks.append(loc("Network connections to ports these families use (1224, 2245, 8637)"))
        let lsof = capture("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED"])
        for line in lsof.split(separator: "\n").dropFirst() {
            let l = String(line)
            guard let arrow = l.range(of: "->") else { continue }
            let remote = l[arrow.upperBound...].split(separator: " ").first.map(String.init) ?? ""
            if let port = remote.split(separator: ":").last.flatMap({ Int($0) }), let family = ports[port] {
                items.append(Item(level: .review, title: loc("Connection to port \(port)"), detail: loc("\(family). Other software can use this port. \(l)"), path: nil))
            }
        }

        // 8. Projects that would run code when opened in VS Code or Cursor.
        checks.append(loc("Projects in Downloads, Desktop, Documents and common code folders whose .vscode/tasks.json runs when the folder is opened"))
        for folder in ["Downloads", "Desktop", "Documents", "Code", "Projects", "Developer", "src", "repos", "git", "GitHub"] {
            items += autoRunTasks(under: home.appendingPathComponent(folder), depth: 5)
        }

        return Result(ranAt: Date(), items: items.sorted { $0.level > $1.level }, checks: checks)
    }

    /// Why a launch agent or cron command looks odd, or nil.
    static func suspiciousCommand(_ command: String, home: String) -> String? {
        let range = NSRange(command.startIndex..., in: command)
        if downloadAndRun.firstMatch(in: command, range: range) != nil { return loc("downloads and runs code") }
        if command.contains("/var/tmp/") || command.contains("/tmp/") || command.contains("/private/tmp/") { return loc("runs a program from a temporary folder") }
        if command.contains("/Users/Shared/") { return loc("runs a program from /Users/Shared") }
        // A program inside a hidden folder in the home folder (but not well-known tool folders).
        let allowed = ["/.local/", "/.cargo/", "/.rbenv/", "/.pyenv/", "/.nvm/", "/.volta/", "/.docker/", "/.orbstack/", "/.rd/", "/.sdkman/", "/.bun/", "/.deno/", "/.asdf/", "/.config/", "/.npm-global/", "/.dotnet/", "/.gem/", "/.jenv/", "/.goenv/", "/.colima/"]
        if let r = command.range(of: home + "/."), !allowed.contains(where: { command[r.lowerBound...].dropFirst(home.count).hasPrefix($0) }) {
            return loc("runs a program from a hidden folder in your home folder")
        }
        return nil
    }

    static func autoRunTasks(under root: URL, depth: Int) -> [Item] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        var found: [Item] = []
        var queue: [(URL, Int)] = [(root, 0)]
        var visited = 0
        let skip: Set<String> = ["node_modules", ".git", "Library", "vendor", ".build", "build", "dist", "Pods", "DerivedData", ".venv", "venv"]
        while !queue.isEmpty, visited < 40_000 {
            let (dir, level) = queue.removeFirst()
            visited += 1
            let tasks = dir.appendingPathComponent(".vscode/tasks.json")
            if let data = fm.contents(atPath: tasks.path), data.count < 2_000_000 {
                let text = String(decoding: data, as: UTF8.self)
                if text.contains("folderOpen") {
                    let runs = downloadAndRun.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
                    found.append(Item(level: runs ? .known : .review,
                                      title: loc("\(dir.lastPathComponent): .vscode/tasks.json runs when the folder is opened"),
                                      detail: runs ? loc("It downloads and runs code — the trick used in fake-interview repositories. If you opened this folder in VS Code or Cursor and allowed it, treat the Mac as compromised.")
                                                   : loc("Opening this folder in VS Code or Cursor (and trusting it) starts a task automatically. Check what it runs."),
                                      path: tasks.path))
                }
            }
            guard level < depth, let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { continue }
            for child in children {
                let name = child.lastPathComponent
                if skip.contains(name) || (name.hasPrefix(".") && name != ".vscode") { continue }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isDirectory == true && values?.isSymbolicLink != true && !name.hasSuffix(".app") { queue.append((child, level + 1)) }
            }
        }
        return found
    }

    static func capture(_ tool: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
