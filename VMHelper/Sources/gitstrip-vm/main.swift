// gitstrip-vm: runs one command for GitStrip's sandbox inside its own Linux virtual machine, using
// Apple's Containerization framework. GitStrip ships it inside the app (Contents/Helpers) and runs it
// the same way it runs Docker, Podman or Apple's container tool.
//
//   gitstrip-vm prepare                 make sure the Linux kernel and the init image are here
//   gitstrip-vm run [options] -- cmd…   run cmd in a new virtual machine, then delete it
//   gitstrip-vm version
//
// run options:
//   --project DIR      folder shared with the machine as /work (the only folder it can see)
//   --workdir PATH     working folder inside the machine (default /work)
//   --image REF        OCI image, e.g. docker.io/library/node:lts
//   --user NAME        user to run as (looked up in the image's /etc/passwd); default root
//   --cpus N           default 2
//   --memory-gb N      default 3
//   --offline          no network interface at all
//   --tty              attach this terminal (for an interactive shell)
//   --name NAME        name for the machine (shown in messages and used for clean-up)
//
// What the machine gets: its own Linux kernel (so a kernel bug in the project's code does not reach
// macOS), the project copy at /work and nothing else from the Mac: no home folder, keychain, SSH agent,
// environment variables or credentials. The command runs with no Linux capabilities and cannot gain
// privileges. With the network on, the machine has its own address on a private network that only
// this Mac can reach; GitStrip prints it so the project's web server can be opened in a browser.

import Containerization
import ContainerizationExtras
import ContainerizationOCI
import ContainerizationOS
import CryptoKit
import Foundation

let helperVersion = "1.0.0"

/// Everything the helper downloads is pinned by checksum.
enum Pinned {
    /// The small init system that starts inside every machine, published by Apple with the framework.
    static let initImage = "ghcr.io/apple/containerization/vminit:0.60.1@sha256:30b01c0bc96b66d49db90bbd47e9e50b7f095cbf9a9c4bff0a6a84717ee998b9"
    /// The Linux kernel Apple's container tool uses, from the Kata Containers project.
    static let kernelName = "vmlinux-6.18.56-208-debug"
    static let kernelSHA256 = "98a1005f8cc395e99b85775b9dce2b239190520b102bf549f4225104dcd7f511"
    static let kataURL = URL(string: "https://github.com/kata-containers/kata-containers/releases/download/4.3.1/kata-static-4.3.1-arm64.tar.zst")!
    static let kataSHA256 = "2c5bf7cde334ad5307d482f45cceda496f91c9b6b96f5278c47f4f4eac1bbae6"
    static let kataBytes: Int64 = 676_287_269
}

enum Paths {
    static var root: URL {
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_VM_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GitStrip/VM", isDirectory: true)
    }
    static var kernel: URL { root.appendingPathComponent("kernel/\(Pinned.kernelName)") }
    static var images: URL { root.appendingPathComponent("images", isDirectory: true) }
    static var snapshots: URL { root.appendingPathComponent("snapshots", isDirectory: true) }
    static var running: URL { root.appendingPathComponent("running", isDirectory: true) }
    /// Where Apple's container tool keeps the same kernel, if it is installed.
    static var appleKernel: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.container/kernels/\(Pinned.kernelName)")
    }
}

struct HelperError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Messages for the person go to standard error, prefixed so GitStrip can tell them apart from the project's output.
func say(_ message: String) {
    FileHandle.standardError.write(Data("GitStrip VM: \(message)\n".utf8))
}

// MARK: - Downloads and checks

func sha256(of file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Downloads a large file to disk, reporting progress every 10%.
final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private let destination: URL
    private var lastReported = -1

    init(to destination: URL) { self.destination = destination }

    static func fetch(_ url: URL, to destination: URL) async throws {
        let download = Download(to: destination)
        let session = URLSession(configuration: .ephemeral, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        _ = try await withCheckedThrowingContinuation { continuation in
            download.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : Pinned.kataBytes
        let percent = Int(totalBytesWritten * 100 / max(total, 1)) / 10 * 10
        if percent != lastReported {
            lastReported = percent
            say("downloaded \(percent)%")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(HelperError("the download failed (HTTP \(http.statusCode))")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// The Linux kernel: GitStrip's own copy, else Apple's container tool's copy, else the Kata Containers
/// release it comes from. GitStrip does not redistribute the kernel itself.
func ensureKernel() async throws -> URL {
    let fm = FileManager.default
    let kernel = Paths.kernel
    if fm.fileExists(atPath: kernel.path) {
        if try sha256(of: kernel) == Pinned.kernelSHA256 { return kernel }
        try fm.removeItem(at: kernel)
    }
    try fm.createDirectory(at: kernel.deletingLastPathComponent(), withIntermediateDirectories: true)

    if fm.fileExists(atPath: Paths.appleKernel.path), (try? sha256(of: Paths.appleKernel)) == Pinned.kernelSHA256 {
        try fm.copyItem(at: Paths.appleKernel, to: kernel)
        say("using the Linux kernel that Apple's container tool already downloaded")
        return kernel
    }

    say("downloading the Linux kernel from the Kata Containers project (\(Pinned.kataBytes / 1_000_000) MB, needed once)…")
    let work = Paths.root.appendingPathComponent("kernel/download-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let tarball = work.appendingPathComponent("kata.tar.zst")
    try await Download.fetch(Pinned.kataURL, to: tarball)
    guard try sha256(of: tarball) == Pinned.kataSHA256 else {
        throw HelperError("the kernel download does not match its published checksum, so it was not used")
    }

    let extract = Process()
    extract.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
    extract.arguments = ["-x", "-f", tarball.path, "-C", work.path, "--include", "*/\(Pinned.kernelName)"]
    try extract.run()
    extract.waitUntilExit()
    let found = fm.enumerator(at: work, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }
        .first { $0.lastPathComponent == Pinned.kernelName }
    guard extract.terminationStatus == 0, let found, try sha256(of: found) == Pinned.kernelSHA256 else {
        throw HelperError("could not find the expected Linux kernel in the Kata Containers release")
    }
    try fm.moveItem(at: found, to: kernel)
    say("Linux kernel ready")
    return kernel
}

func makeManager(network: Bool) async throws -> ContainerManager {
    let kernel = try await ensureKernel()
    let fm = FileManager.default
    try fm.createDirectory(at: Paths.images, withIntermediateDirectories: true)
    let store = try ImageStore(path: Paths.images)
    if (try? await store.get(reference: Pinned.initImage)) == nil {
        say("downloading the virtual machine's init system (about 30 MB, needed once)…")
    }
    return try await ContainerManager(
        kernel: Kernel(path: kernel, platform: .linuxArm),
        initfsReference: Pinned.initImage,
        imageStore: store,
        network: network ? try VmnetNetwork() : nil,
        // One unpacked copy of each image, cloned (copy-on-write) for every run.
        snapshots: try SnapshotManager(path: Paths.snapshots, capacityInBytes: 32.gib()))
}

// MARK: - Standard input and output

final class OutputWriter: Writer, @unchecked Sendable {
    let handle: FileHandle
    init(_ handle: FileHandle) { self.handle = handle }
    func write(_ data: Data) throws { try handle.write(contentsOf: data) }
    func close() throws {}
}

final class InputReader: ReaderStream, @unchecked Sendable {
    func stream() -> AsyncStream<Data> {
        AsyncStream { continuation in
            FileHandle.standardInput.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
        }
    }
}

// MARK: - Clean-up

/// Records which machines are running, so one left behind by a crash or a force quit is deleted next time.
enum Running {
    static func mark(_ id: String) throws {
        try FileManager.default.createDirectory(at: Paths.running, withIntermediateDirectories: true)
        try Data("\(getpid())".utf8).write(to: Paths.running.appendingPathComponent(id))
    }

    static func unmark(_ id: String) {
        try? FileManager.default.removeItem(at: Paths.running.appendingPathComponent(id))
    }

    static func removeAbandoned(_ manager: inout ContainerManager) {
        let fm = FileManager.default
        guard let ids = try? fm.contentsOfDirectory(atPath: Paths.running.path) else { return }
        for id in ids {
            let file = Paths.running.appendingPathComponent(id)
            let pid = (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if let pid, kill(pid, 0) == 0 || errno == EPERM { continue }      // still running
            try? manager.delete(id)
            try? fm.removeItem(at: file)
        }
    }
}

/// Stops the machine when GitStrip asks (SIGTERM) or the terminal is closed or interrupted.
final class Shutdown: @unchecked Sendable {
    static let shared = Shutdown()
    private let lock = NSLock()
    private var action: (@Sendable () async -> Void)?
    private var sources: [DispatchSourceSignal] = []
    private var received: Int32?

    /// The signal that stopped the run, if one did.
    var stoppedBy: Int32? { lock.lock(); defer { lock.unlock() }; return received }

    func install(_ action: @escaping @Sendable () async -> Void) {
        lock.lock(); self.action = action; lock.unlock()
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler { [weak self] in self?.fire(sig) }
            source.resume()
            sources.append(source)
        }
    }

    private func fire(_ sig: Int32) {
        lock.lock(); let action = self.action; self.action = nil; received = received ?? sig; lock.unlock()
        guard let action else { return }
        Task {
            await action()
            exit(128 + sig)
        }
    }
}

// MARK: - Commands

struct RunOptions {
    var project: String?
    var workdir = "/work"
    var image = "docker.io/library/node:lts"
    var user: String?
    var cpus = 2
    var memoryGB = 3
    var network = true
    var tty = false
    var name = "gitstrip-sandbox"
    var command: [String] = []

    init(_ args: ArraySlice<String>) throws {
        var args = args
        func value(_ flag: String) throws -> String {
            guard let next = args.popFirst() else { throw HelperError("\(flag) needs a value") }
            return next
        }
        while let arg = args.popFirst() {
            switch arg {
            case "--project": project = try value(arg)
            case "--workdir": workdir = try value(arg)
            case "--image": image = try value(arg)
            case "--user": user = try value(arg)
            case "--cpus": cpus = max(1, Int(try value(arg)) ?? 2)
            case "--memory-gb": memoryGB = max(1, Int(try value(arg)) ?? 3)
            case "--offline": network = false
            case "--tty": tty = true
            case "--name": name = try value(arg)
            case "--": command = Array(args); args = []
            default: throw HelperError("unknown option \(arg)")
            }
        }
        if command.isEmpty { command = ["bash"] }
        guard project != nil else { throw HelperError("--project is required") }
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw HelperError("--name may contain only letters, digits, - and _")
        }
    }
}

/// The machine's network takes a few seconds after boot before outside connections work (longer on some
/// Macs, for example with a VPN's network filter), which would make `npm install` fail at random. With the
/// network on and a bash command, wait until a well-known site answers, for up to about 30 seconds.
func waitForNetwork(_ options: RunOptions) -> [String] {
    guard options.network, options.command.first == "bash" else { return options.command }
    let script = """
    if command -v timeout >/dev/null 2>&1; then
      n=0
      until timeout 1 bash -c 'exec 3<>/dev/tcp/github.com/443' 2>/dev/null; do
        n=$((n+1))
        [ "$n" = 4 ] && echo "GitStrip VM: waiting for the network to start…" >&2
        [ "$n" -ge 30 ] && { echo "GitStrip VM: the network is not answering yet; carrying on." >&2; break; }
        sleep 0.5
      done
    fi
    exec "$@"
    """
    return ["bash", "-c", script, "bash"] + options.command
}

func run(_ options: RunOptions) async throws -> Int32 {
    guard let projectPath = options.project else { throw HelperError("--project is required") }
    let project = URL(fileURLWithPath: projectPath).standardizedFileURL
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: project.path, isDirectory: &isDirectory), isDirectory.boolValue else {
        throw HelperError("the project folder does not exist: \(project.path)")
    }

    var manager = try await makeManager(network: options.network)
    Running.removeAbandoned(&manager)

    let image: Containerization.Image
    if let local = try? await manager.imageStore.get(reference: options.image) {
        image = local
    } else {
        say("downloading the \(options.image) image (first time only; this can take a few minutes)…")
        image = try await manager.imageStore.get(reference: options.image, pull: true)
    }
    if let snapshots = manager.snapshots, (try? await snapshots.get(image)) == nil {
        say("preparing the image for first use (a minute or two)…")
    }

    let terminal = options.tty ? try? Terminal.current : nil
    let id = "\(options.name)-\(UUID().uuidString.prefix(6).lowercased())"
    try Running.mark(id)
    let container = try await manager.create(
        id, image: image, networking: options.network,
        vm: VMResources(cpus: options.cpus,
                        memoryInBytes: UInt64(options.memoryGB).gib() + VMResources.guestMemoryOverhead)
    ) { config in
        config.cpus = options.cpus
        config.memoryInBytes = UInt64(options.memoryGB).gib()
        config.hostname = "sandbox"
        config.useInit = true
        config.mounts.append(.share(source: project.path, destination: "/work"))
        config.process.arguments = waitForNetwork(options)
        config.process.workingDirectory = options.workdir
        if let user = options.user { config.process.user = User(username: user) }
        let home = options.user.map { "/home/\($0)" } ?? "/root"
        config.process.environmentVariables = config.process.environmentVariables.filter { !$0.hasPrefix("HOME=") }
            + ["HOME=\(home)", "GITSTRIP_SANDBOX=1"] + (terminal != nil ? ["TERM=xterm-256color"] : [])
        // No Linux capabilities and no way to gain any (setuid programs such as sudo stop working).
        config.process.capabilities = LinuxCapabilities(capabilities: [])
        config.process.noNewPrivileges = true
        if let terminal {
            config.process.setTerminalIO(terminal: terminal)
        } else {
            config.process.stdin = InputReader()
            config.process.stdout = OutputWriter(.standardOutput)
            config.process.stderr = OutputWriter(.standardError)
        }
    }

    let cleanup: @Sendable () async -> Void = { [manager] in
        var manager = manager
        try? await container.stop()
        try? manager.delete(id)
        Running.unmark(id)
        terminal?.tryReset()
    }
    Shutdown.shared.install(cleanup)

    do {
        try await container.create()
        try await container.start()
    } catch {
        await cleanup()
        throw error
    }
    if let terminal {
        try? terminal.setraw()
        try? await container.resize(to: terminal.size)
    }
    if let address = container.interfaces.first?.ipv4Address.description.split(separator: "/").first {
        // GitStrip reads this line to link to the project's web server.
        say("address \(address)")
    } else if !options.network {
        say("no network")
    }

    let status = try await container.wait()
    await cleanup()
    // Stopped on request: report that rather than the exit code of the killed command.
    if let sig = Shutdown.shared.stoppedBy { return 128 + sig }
    return status.exitCode
}

// MARK: - Entry point

func main() async -> Int32 {
    let args = CommandLine.arguments.dropFirst()
    do {
        switch args.first {
        case "prepare":
            var manager = try await makeManager(network: false)
            Running.removeAbandoned(&manager)
            say("ready")
            return 0
        case "run":
            return try await run(RunOptions(args.dropFirst()))
        case "version", "--version":
            print("gitstrip-vm \(helperVersion) (containerization 0.60.1, kernel \(Pinned.kernelName))")
            return 0
        default:
            FileHandle.standardError.write(Data("usage: gitstrip-vm prepare | run [options] -- command… | version\n".utf8))
            return 64
        }
    } catch {
        say("error: \(error)")
        return 1
    }
}

exit(await main())
