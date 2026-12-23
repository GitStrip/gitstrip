import Foundation

/// Runs a cleaned project inside a Linux container, so `npm install`, `npm start` and the like can
/// be tried without giving the project's code access to the Mac.
///
/// GitStrip never runs the project on the Mac: it prepares a *copy* of the cleaned project, then runs
/// the command you choose (npm install && npm start, say) inside the container and shows its output
/// in GitStrip's own window. For an interactive shell it writes a start script and gives you the
/// command to paste into a terminal. The container gets:
/// - only that copy, mounted at /work — not the home folder, keychain, SSH agent, git credentials,
///   browser profiles or wallets;
/// - no environment variables from the Mac;
/// - its ports published on 127.0.0.1 only, so the app can be opened in a browser on this Mac but
///   not from the network;
/// - with Docker or Podman, no Linux capabilities, no privilege escalation and limits on processes,
///   memory and CPU. Apple's `container` tool runs every container in its own lightweight VM.
///
/// On macOS 26 or later GitStrip also has a built-in sandbox that needs nothing installed: its helper,
/// gitstrip-vm (in Contents/Helpers), starts a new Linux virtual machine for each run with Apple's
/// Containerization framework. The machine has its own kernel, no capabilities and only the project
/// copy, and its web server is reached at the machine's own address on a network only this Mac can see.
///
/// This is deliberately not a VS Code dev container: VS Code forwards your git credentials, SSH
/// agent and .gitconfig into dev containers by default, which is exactly what interview malware wants.
public enum Sandbox {
    public enum Runtime: String, CaseIterable, Sendable, Identifiable {
        case builtIn, appleContainer, docker, podman
        public var id: String { rawValue }

        public var name: String {
            switch self {
            case .builtIn: return loc("Built in (virtual machine)")
            case .appleContainer: return loc("Apple container")
            case .docker: return "Docker"
            case .podman: return "Podman"
            }
        }

        var executableName: String {
            switch self {
            case .builtIn: return "gitstrip-vm"
            case .appleContainer: return "container"
            case .docker: return "docker"
            case .podman: return "podman"
            }
        }

        /// Where installers put the command-line tool. Apps launched from Finder do not get the shell's PATH.
        var candidates: [String] {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            switch self {
            case .builtIn: return Sandbox.builtInHelperCandidates
            case .appleContainer: return ["/usr/local/bin/container", "/opt/homebrew/bin/container"]
            case .docker: return ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "\(home)/.orbstack/bin/docker",
                                  "\(home)/.docker/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker",
                                  "\(home)/.rd/bin/docker"]
            case .podman: return ["/opt/homebrew/bin/podman", "/usr/local/bin/podman", "/opt/podman/bin/podman"]
            }
        }

    }

    /// The built-in sandbox's helper: inside the app, or GITSTRIP_VM_HELPER for development and tests.
    /// It is offered on macOS 26 or later, which the virtual machine's network needs.
    static var builtInHelperCandidates: [String] {
        #if os(macOS)
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) else { return [] }
        var paths: [String] = []
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_VM_HELPER"], !override.isEmpty { paths.append(override) }
        // GitStrip.app/Contents/MacOS/<executable> → GitStrip.app/Contents/Helpers/gitstrip-vm
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        paths.append(executable.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Helpers/gitstrip-vm").path)
        return paths
        #else
        return []
        #endif
    }

    public struct Installed: Sendable, Identifiable, Hashable {
        public let runtime: Runtime
        public let executable: URL
        /// Whether the tool accepts the hardening flags (unprivileged user, no capabilities, no network).
        /// Docker and Podman always do; Apple's container tool does from version 0.6 or so (tested with 1.8).
        public let hardened: Bool
        public var id: String { runtime.rawValue }
        public var supportsNoNetwork: Bool { hardened }

        public init(runtime: Runtime, executable: URL, hardened: Bool = true) {
            self.runtime = runtime
            self.executable = executable
            self.hardened = hardened
        }
    }

    /// Ready-made images. Node images also include Python 3, git and build tools.
    public struct Image: Sendable, Hashable, Identifiable {
        public let name: String
        public let reference: String
        public let user: String?
        public var id: String { reference }
    }

    public static let images: [Image] = [
        Image(name: loc("Node.js (LTS) — also has Python 3 and git"), reference: "docker.io/library/node:lts", user: "node"),
        Image(name: "Python 3", reference: "docker.io/library/python:3", user: nil),
        Image(name: "Go", reference: "docker.io/library/golang:1", user: nil),
        Image(name: "Ruby", reference: "docker.io/library/ruby:3", user: nil),
        Image(name: loc("PHP with Composer"), reference: "docker.io/library/composer:latest", user: nil),
    ]

    /// Common development-server ports, published on 127.0.0.1 only.
    public static let defaultPorts = [3000, 4200, 5000, 5173, 8000, 8080]

    public struct Options: Sendable {
        public var image: Image
        public var ports: [Int]
        public var network: Bool
        public var memoryGB: Int
        public var cpus: Int

        public init(image: Image = Sandbox.images[0], ports: [Int] = Sandbox.defaultPorts, network: Bool = true,
                    memoryGB: Int = 3, cpus: Int = 2) {
            self.image = image
            self.ports = ports
            self.network = network
            self.memoryGB = memoryGB
            self.cpus = cpus
        }
    }

    public static func detect() -> [Installed] {
        let fm = FileManager.default
        return Runtime.allCases.compactMap { runtime in
            runtime.candidates.first { fm.isExecutableFile(atPath: $0) }.map { path in
                let executable = URL(fileURLWithPath: path)
                return Installed(runtime: runtime, executable: executable,
                                 hardened: runtime != .appleContainer || appleContainerIsHardenable(executable))
            }
        }
    }

    /// Older versions of Apple's container tool lack --cap-drop and --user; ask its help text.
    static func appleContainerIsHardenable(_ executable: URL) -> Bool {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["run", "--help"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return false }
        let help = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return help.contains("--cap-drop") && help.contains("--user")
    }

    public static var directory: URL {
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_SANDBOX_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GitStrip/Sandboxes", isDirectory: true)
    }

    public struct Prepared: Sendable {
        /// The sandbox's own folder: the project copy and the start script.
        public let folder: URL
        /// The copy of the project that the container sees as /work.
        public let project: URL
        public let script: URL
        /// The interactive `run … bash` command the script uses.
        public let command: [String]
        /// The container's working folder: /work, or the project's single top-level folder inside it.
        public let workdir: String
        public let containerName: String
        /// A first guess at the command that starts the project.
        public let suggestedCommand: String
    }

    /// Copies (or, for an archive, extracts) the cleaned project into a new sandbox folder and writes
    /// a start script for `installed`. Nothing is run.
    public static func prepare(cleaned: URL, name: String, installed: Installed, options: Options) throws -> Prepared {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let safeName = String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }.prefix(60))
        let folder = directory.appendingPathComponent("\(safeName)-\(stamp)", isDirectory: true)
        let project = folder.appendingPathComponent("project", isDirectory: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            if ArchiveTool.isArchive(cleaned) {
                try ArchiveTool.extract(cleaned, to: project)
            } else {
                for item in try fm.contentsOfDirectory(atPath: cleaned.path) {
                    try fm.copyItem(at: cleaned.appendingPathComponent(item), to: project.appendingPathComponent(item))
                }
            }
            // The copy is inside Application Support, out of sight of Finder and the Downloads watcher.
            // Mark it as downloaded so macOS treats anything in it as untrusted if it is opened on the Mac.
            Workspace.markQuarantined(project, from: nil)

            let containerName = "gitstrip-sandbox-\(UUID().uuidString.prefix(8).lowercased())"
            // Archives usually hold one top-level folder: start there.
            let top = (try? fm.contentsOfDirectory(atPath: project.path))?.filter { !$0.hasPrefix(".") } ?? []
            var isDir: ObjCBool = false
            let workdir = top.count == 1 && fm.fileExists(atPath: project.appendingPathComponent(top[0]).path, isDirectory: &isDir) && isDir.boolValue
                ? "/work/\(top[0])" : "/work"
            let hostWorkdir = workdir == "/work" ? project : project.appendingPathComponent(top[0])
            let command = runCommand(installed, project: project, containerName: containerName, options: options, workdir: workdir)
            let script = folder.appendingPathComponent("start-sandbox.command")
            try startScript(installed, command: command, project: project, options: options)
                .write(to: script, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            return Prepared(folder: folder, project: project, script: script, command: command, workdir: workdir,
                            containerName: containerName, suggestedCommand: suggestCommand(hostWorkdir))
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// Cleans the sandbox's project copy again after a run. The project's code could write to its copy
    /// while it ran — a new git hook or config, a `.vscode` task, an AI assistant config — and the copy
    /// stays on the Mac (Show Sandbox Folder), so anything it planted would run there when the folder
    /// is opened in an editor or git is used in it. Everything strippable is removed except
    /// node_modules, which an install inside the sandbox creates on purpose; executable bits are left
    /// so the project's own tools still run in the next sandbox session.
    /// Returns the locations removed (empty when the run left nothing behind).
    public static func recleanAfterRun(_ project: URL) throws -> [String] {
        let workspace = try Workspace(source: project)
        defer { workspace.cleanUp() }
        let report = try workspace.scanAll()
        let chosen = report.strippable.filter { $0.loopholeID != "node-modules" }
        guard !chosen.isEmpty else { return [] }
        _ = try workspace.strip(chosen, report: report, clearExecutableBits: false)
        return chosen.map(\.location)
    }

    /// The `run` command, as an argument list. Ports are included only when `ports` is true; the start
    /// script adds them itself, skipping any port something on the Mac is already using.
    /// With `shellCommand`, the container runs that command (bash -lc) without a terminal, for
    /// GitStrip's own output view; otherwise it starts an interactive bash. `publish` overrides the
    /// published ports (GitStrip passes only ports that are free on the Mac).
    public static func runCommand(_ installed: Installed, project: URL, containerName: String, options: Options,
                                  ports: Bool = true, workdir: String = "/work", shellCommand: String? = nil,
                                  publish: [Int]? = nil) -> [String] {
        if installed.runtime == .builtIn {
            // The helper applies the hardening itself; the machine gets its own address instead of published ports.
            var args = [installed.executable.path, "run", "--name", containerName, "--project", project.path,
                        "--workdir", workdir, "--image", options.image.reference,
                        "--cpus", "\(options.cpus)", "--memory-gb", "\(options.memoryGB)"]
            if let user = options.image.user { args += ["--user", user] }
            if !options.network { args.append("--offline") }
            if shellCommand == nil { args.append("--tty") }
            args += ["--", "bash"]
            if let shellCommand { args += ["-lc", shellCommand] }
            return args
        }
        var args = [installed.executable.path, "run", "--rm", shellCommand == nil ? "-it" : "-i", "--name", containerName,
                    "--volume", "\(project.path):/work", "--workdir", workdir,
                    "--memory", "\(options.memoryGB)g", "--cpus", "\(options.cpus)"]
        if installed.hardened {
            args += ["--cap-drop", "ALL", "--init"]
            if let user = options.image.user { args += ["--user", user] }
            if !options.network { args += ["--network", "none"] }
        }
        if installed.runtime != .appleContainer {
            // Apple's tool runs each container in its own virtual machine and has no equivalents for these.
            args += ["--hostname", "sandbox", "--security-opt", "no-new-privileges", "--pids-limit", "2048"]
        }
        args += ["--env", "GITSTRIP_SANDBOX=1"]
        if options.network && ports {
            for port in publish ?? options.ports { args += ["--publish", "127.0.0.1:\(port):\(port)"] }
        }
        args += [options.image.reference, "bash"]
        if let shellCommand { args += ["-lc", shellCommand] }
        return args
    }

    /// Stops a running sandbox container (it is removed as it stops, because it was started with --rm).
    /// Empty for the built-in sandbox: its helper stops and deletes the machine when it is sent SIGTERM.
    public static func stopCommand(_ installed: Installed, containerName: String) -> [String] {
        if installed.runtime == .builtIn { return [] }
        return installed.runtime == .appleContainer
            ? [installed.executable.path, "stop", containerName]
            : [installed.executable.path, "rm", "--force", containerName]
    }

    /// Gets the container tool ready, without asking anything (GitStrip's window cannot answer a
    /// prompt): Apple's container tool needs its service running, and on first use a Linux kernel;
    /// Podman needs its Linux machine, created once (about 1 GB) and then started. Docker Desktop,
    /// OrbStack and Colima are started by the person. Returns false when the tool could not be readied.
    @discardableResult
    public static func readyService(_ installed: Installed, log: (String) -> Void = { _ in }) -> Bool {
        let exe = installed.executable.path
        let environment = ["PATH": toolPath(installed), "HOME": NSHomeDirectory()]
        func run(_ args: [String]) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: exe)
            process.arguments = args
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
        switch installed.runtime {
        case .builtIn:
            // Fetches the Linux kernel and init image the first time; the helper reports its progress.
            return streamLines([exe, "prepare"], environment: environment, log: log) == 0
        case .appleContainer:
            if run(["system", "status"]) == 0 { return true }
            log(loc("Starting Apple's container service (the first time, it downloads a small Linux kernel)…") + "\n")
            return run(["system", "start", "--enable-kernel-install"]) == 0 || run(["system", "start"]) == 0
        case .podman:
            if run(["info"]) == 0 { return true }
            if run(["machine", "start"]) == 0 { return true }
            log(loc("Setting up Podman's Linux machine for the first time (a download of about 1 GB)…") + "\n")
            _ = run(["machine", "init"])
            return run(["machine", "start"]) == 0
        case .docker:
            if run(["info"]) == 0 { return true }
            log(loc("Docker is not running. Start Docker Desktop, OrbStack or Colima, then run this again.") + "\n")
            return false
        }
    }

    /// Runs a command and passes each line it prints to `log` as it arrives.
    static func streamLines(_ args: [String], environment: [String: String], log: (String) -> Void) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = Array(args.dropFirst())
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        var pending = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                log(String(decoding: pending[pending.startIndex...newline], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...newline)
            }
        }
        if !pending.isEmpty { log(String(decoding: pending, as: UTF8.self) + "\n") }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// The machine's address, from the helper's "GitStrip VM: address 192.168.64.2" line.
    public static func builtInAddress(in output: String) -> String? {
        for line in output.split(separator: "\n").reversed() where line.hasPrefix("GitStrip VM: address ") {
            let address = line.dropFirst("GitStrip VM: address ".count).trimmingCharacters(in: .whitespaces)
            let parts = address.split(separator: ".")
            if parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) { return address }
        }
        return nil
    }

    /// The ports nothing on the Mac is already listening on. A port counts as busy when a connection to
    /// 127.0.0.1 succeeds, which covers listeners on 127.0.0.1 and on every address. (Trying to bind the
    /// port instead gives false alarms: a connection that has just closed keeps it in TIME_WAIT for a
    /// while, although the container tool could use it.)
    public static func freePorts(_ ports: [Int]) -> [Int] {
        #if canImport(Darwin)
        return ports.filter { port in
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port).bigEndian)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            // A local connect answers at once: refused when nothing listens.
            let connected = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            return !connected
        }
        #else
        return ports
        #endif
    }

    /// PATH for the container tool when GitStrip starts it: apps get a bare PATH, and Docker needs its
    /// credential helper (docker-credential-desktop and friends) on it.
    public static func toolPath(_ installed: Installed) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ([installed.executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                 "/Applications/Docker.app/Contents/Resources/bin", "\(home)/.orbstack/bin", "\(home)/.docker/bin",
                 "/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    }

    /// A first guess at how to start the project, from the files in its folder.
    public static func suggestCommand(_ folder: URL) -> String {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(name).path) }
        if has("package.json") {
            let scripts = (try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("package.json")))) as? [String: Any]
            let names = (scripts?["scripts"] as? [String: Any])?.keys.map { $0 } ?? []
            let installer = has("pnpm-lock.yaml") ? "npx --yes pnpm install" : has("yarn.lock") ? "npx --yes yarn install" : "npm install"
            if names.contains("dev") { return "\(installer) && npm run dev" }
            if names.contains("start") { return "\(installer) && npm start" }
            return installer
        }
        if has("requirements.txt") { return "python3 -m venv /tmp/venv && /tmp/venv/bin/pip install -r requirements.txt" }
        if has("go.mod") { return "go run ." }
        if has("composer.json") { return "composer install" }
        if has("Gemfile") { return "bundle install" }
        return "ls -la"
    }

    static func shellQuote(_ s: String) -> String {
        if s.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@".contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func startScript(_ installed: Installed, command: [String], project: URL, options: Options) -> String {
        let exe = shellQuote(installed.executable.path)
        let name = command[command.firstIndex(of: "--name")! + 1]
        let workdir = command[command.firstIndex(of: "--workdir")! + 1]
        let base = runCommand(installed, project: project, containerName: name, options: options, ports: false, workdir: workdir)
        let head = base.dropLast(2).map(shellQuote).joined(separator: " ")          // everything before the image
        let tail = base.suffix(2).map(shellQuote).joined(separator: " ")             // image and shell
        let wantedPorts = options.network ? options.ports.map(String.init).joined(separator: " ") : ""
        var setup = ""
        switch installed.runtime {
        case .builtIn:
            setup = """
            \(exe) prepare || { echo "Could not prepare GitStrip's built-in sandbox."; exit 1; }
            # The virtual machine has its own address, printed when it starts; nothing is published on this Mac.
            WANTED=""
            """
        case .appleContainer:
            setup = """
            \(exe) system status >/dev/null 2>&1 || \(exe) system start --enable-kernel-install || \(exe) system start || { echo "Could not start Apple's container service."; exit 1; }
            # Older versions of Apple's container tool cannot publish ports.
            if ! \(exe) run --help 2>&1 | grep -q -- '--publish'; then
              [ -n "$WANTED" ] && echo "This version of Apple's container tool cannot publish ports: the project's web server will not be reachable from your browser."
              WANTED=""
            fi
            """
        case .docker:
            setup = """
            \(exe) info >/dev/null 2>&1 || { echo "Docker is not running. Start Docker Desktop (or OrbStack / Colima) and run this again."; exit 1; }
            """
        case .podman:
            setup = """
            \(exe) info >/dev/null 2>&1 || \(exe) machine start || { echo "Setting up Podman's Linux machine (about 1 GB)…"; \(exe) machine init && \(exe) machine start; } || { echo "Could not start the Podman machine."; exit 1; }
            """
        }
        let networkLine = options.network
            ? "It does have internet access, so code can still download more code\n and contact its owners — but it finds nothing of yours to steal."
            : "It has NO network access."
        return """
        #!/bin/bash
        # GitStrip sandbox — written by GitStrip \(GitStripInfo.version). Runs the cleaned project inside a
        # \(installed.runtime.name) container that sees only this copy of the project:
        # \(project.path)
        set -u
        clear
        cat <<'INFO'
        ──────────────────────────────────────────────────────────────────────────
         GitStrip sandbox (\(installed.runtime.name), image \(options.image.reference))

         You are about to get a shell INSIDE a Linux container. Run the project's
         commands there (npm install, npm start, python …). The container sees only
         a copy of the cleaned project, mounted at /work — not your home folder,
         keychain, SSH keys, git credentials, browsers or wallets.

         \(networkLine)

         Type exit to leave. The container is deleted when you leave; the project
         copy stays in GitStrip's Sandboxes folder. Treat that copy as untrusted:
         do not run git, npm or an editor on it from your Mac.
        ──────────────────────────────────────────────────────────────────────────
        INFO
        WANTED="\(wantedPorts)"
        \(setup)
        PUBLISH=()
        OPEN=""
        for p in $WANTED; do
          if /usr/sbin/lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
            echo "Port $p is already in use on this Mac, so it is not published."
          else
            PUBLISH+=(--publish "127.0.0.1:$p:$p"); OPEN="$OPEN http://127.0.0.1:$p"
          fi
        done
        [ -n "$OPEN" ] && echo "Ports published on this Mac only:$OPEN"
        echo "Starting… (the first run downloads the image, which can take a few minutes)"
        \(head) ${PUBLISH[@]+"${PUBLISH[@]}"} \(tail)
        echo
        echo "Sandbox closed. You can close this window."

        """
    }

    public struct InstallOption: Sendable {
        public let name: String
        public let url: String
        public let detail: String
    }

    /// Container tools GitStrip can use, for people who have none.
    public static let installOptions: [InstallOption] = [
        InstallOption(name: loc("Apple container (recommended)"), url: "https://github.com/apple/container/releases",
                      detail: loc("Free and open source, from Apple, for Apple silicon Macs. Each container runs in its own lightweight virtual machine. Install the signed package from the Releases page.")),
        InstallOption(name: "Docker Desktop", url: "https://www.docker.com/products/docker-desktop/",
                      detail: loc("The most widely used option. Free for personal use and small businesses; larger companies need a paid plan.")),
        InstallOption(name: "OrbStack", url: "https://orbstack.dev",
                      detail: loc("A fast, light alternative to Docker Desktop. Free for personal use.")),
        InstallOption(name: "Podman Desktop", url: "https://podman-desktop.io",
                      detail: loc("Free and open source.")),
        InstallOption(name: "Colima", url: "https://github.com/abiosoft/colima",
                      detail: loc("Free and open source, installed with Homebrew (brew install colima docker), for people comfortable in Terminal.")),
    ]

    /// The command to run the start script by hand.
    public static func shellCommand(_ script: URL) -> String { "bash " + shellQuote(script.path) }

    /// Sandbox folders, newest first.
    public static func existing() -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey]) else { return [] }
        return names.filter { $0.hasDirectoryPath }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return a > b
        }
    }
}
