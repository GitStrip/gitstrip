import Foundation
import GitStripCore
import Observation

/// Runs one command inside a sandbox container and collects its output for GitStrip's own window,
/// so nothing depends on Terminal (or on the user's shell start-up files, which can swallow a
/// command typed into a new Terminal window).
@MainActor @Observable
final class SandboxRunner {
    enum State: Equatable { case idle, starting, running, finished(Int32), stopped }

    private(set) var state: State = .idle
    private(set) var output = ""
    private(set) var publishedPorts: [Int] = []
    /// Where the project's web server is reached: 127.0.0.1, or the built-in sandbox machine's own address.
    private(set) var host = "127.0.0.1"

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var installed: Sandbox.Installed?
    @ObservationIgnored private var containerName: String?
    /// The project copy the current run can write to; re-checked when the run ends.
    @ObservationIgnored private var project: URL?

    /// Output is capped so a chatty install cannot use unbounded memory; the start is dropped first.
    private let outputLimit = 400_000

    var isRunning: Bool { state == .starting || state == .running }

    func run(_ prepared: Sandbox.Prepared, installed: Sandbox.Installed, options: Sandbox.Options, command: String) {
        guard !isRunning else { return }
        output = ""
        state = .starting
        self.installed = installed
        project = prepared.project
        // A fresh container name each run, so a stop from the previous run cannot hit this one.
        let name = "\(prepared.containerName)-\(UUID().uuidString.prefix(4).lowercased())"
        containerName = name
        let builtIn = installed.runtime == .builtIn
        host = "127.0.0.1"
        // The built-in sandbox's machine has its own address, so ports in use on the Mac do not matter.
        let ports = options.network ? (builtIn ? options.ports : Sandbox.freePorts(options.ports)) : []
        publishedPorts = ports
        let skipped = options.network ? options.ports.filter { !ports.contains($0) } : []
        let args = Sandbox.runCommand(installed, project: prepared.project, containerName: name, options: options,
                                      workdir: prepared.workdir, shellCommand: command, publish: ports)
        append("$ \(command)\n")
        if !skipped.isEmpty {
            let list = skipped.map(String.init).joined(separator: ", ")
            append((skipped.count == 1 ? loc("(Not publishing port \(list): already in use on this Mac.)")
                                       : loc("(Not publishing ports \(list): already in use on this Mac.)")) + "\n")
        }
        let environment = ["PATH": Sandbox.toolPath(installed), "HOME": NSHomeDirectory(), "LANG": "en_GB.UTF-8"]

        Task.detached { [weak self] in
            // Apple's container tool and Podman need their service running first; the built-in sandbox
            // needs its Linux kernel. Progress is shown as it happens: the first time can take minutes.
            let ready = Sandbox.readyService(installed) { line in
                Task { @MainActor in self?.append(line) }
            }
            guard ready else { await self?.failToStart(); return }
            await self?.launch(args, environment: environment)
        }
    }

    private func launch(_ args: [String], environment: [String: String]) {
        guard state == .starting else { return }
        let installed = self.installed
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = Array(args.dropFirst())
        process.environment = environment
        let out = Pipe()
        let inPipe = Pipe()
        process.standardOutput = out
        process.standardError = out
        process.standardInput = inPipe
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            var text = String(decoding: data, as: UTF8.self)
            // Apple's container tool prints "[5/6] Unpacking init image [0s]" progress lines over and over.
            if installed?.runtime == .appleContainer {
                text = text.replacingOccurrences(of: "(?m)^\\[\\d+/\\d+\\][^\\n\\r]*[\\r\\n]*", with: "", options: .regularExpression)
            }
            Task { @MainActor in self?.append(text) }
        }
        let project = self.project
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            // The project could have written hooks, editor tasks or the like into its copy while it ran.
            let removed: Result<[String], Error>? = project.map { url in Result { try Sandbox.recleanAfterRun(url) } }
            Task { @MainActor in
                guard let self else { return }
                if self.state == .stopped {
                    self.append(loc("[Stopped. The sandbox has been deleted.]") + "\n")
                } else {
                    self.state = .finished(status)
                    self.append("\n" + (status == 0 ? loc("[Finished. The sandbox has been deleted.]")
                                                   : loc("[Ended with exit code \(Int(status)). The sandbox has been deleted.]")) + "\n")
                }
                switch removed {
                case .success(let paths) where !paths.isEmpty:
                    self.append(loc("[While it ran, the project wrote \(paths.count) item(s) into its copy that could run on your Mac. GitStrip removed them:") + "\n"
                                + paths.prefix(50).map { "  " + $0 }.joined(separator: "\n") + "]\n")
                case .failure(let error):
                    self.append(loc("[Could not re-check the project copy: \(error.localizedDescription). Do not open the sandbox folder in an editor or use git in it.]") + "\n")
                default:
                    break
                }
                self.process = nil
                self.input = nil
            }
        }
        do {
            try process.run()
            self.process = process
            input = inPipe.fileHandleForWriting
            state = .running
        } catch {
            append(loc("Could not start \(args[0]): \(error.localizedDescription)") + "\n")
            state = .finished(-1)
        }
    }

    private func failToStart() {
        append((installed.map { loc("[Could not start \($0.runtime.name).]") } ?? loc("[Could not start the container tool.]")) + "\n")
        state = .finished(-1)
    }

    /// Sends a line to the command, for answering a prompt (y/n and similar).
    func send(_ line: String) {
        guard let input else { return }
        append("> \(line)\n")
        try? input.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Stops and removes the container, then the local client.
    func stop() {
        guard isRunning else { return }
        state = .stopped
        append("\n" + loc("[Stopping the sandbox…]") + "\n")
        if let installed, let containerName, !Sandbox.stopCommand(installed, containerName: containerName).isEmpty {
            let args = Sandbox.stopCommand(installed, containerName: containerName)
            let environment = ["PATH": Sandbox.toolPath(installed), "HOME": NSHomeDirectory()]
            let process = self.process
            Task.detached {
                _ = Self.runQuietly(args, environment: environment)
                if process?.isRunning == true { process?.terminate() }
            }
        } else {
            process?.terminate()
        }
    }

    func clear() { if !isRunning { output = "" } }

    private func append(_ text: String) {
        let clean = Self.stripTerminalCodes(text)
        output += clean
        if installed?.runtime == .builtIn, host == "127.0.0.1", let address = Sandbox.builtInAddress(in: clean) {
            host = address
        }
        if output.utf8.count > outputLimit {
            output = loc("[Earlier output removed]") + "\n" + String(output.suffix(outputLimit * 3 / 4))
        }
    }

    /// Removes colour and cursor escape sequences and carriage-return redraws (progress bars), which
    /// would otherwise show as garbage in a plain text view.
    nonisolated static func stripTerminalCodes(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "\u{1B}\\][^\u{07}]*\u{07}", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        // Keep only what follows the last carriage return on each line.
        return result.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in line.split(separator: "\r", omittingEmptySubsequences: false).last.map(String.init) ?? "" }
            .joined(separator: "\n")
    }

    nonisolated private static func runQuietly(_ args: [String], environment: [String: String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = Array(args.dropFirst())
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
