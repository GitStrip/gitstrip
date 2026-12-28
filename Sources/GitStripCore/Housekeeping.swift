import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What a scan leaves running or on disk, so an interrupted scan can be tidied up, and what it is
/// doing right now, so a long scan can say so instead of looking stuck.
public enum Housekeeping {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var folders: Set<String> = []
    nonisolated(unsafe) private static var processes: [ObjectIdentifier: Process] = [:]
    nonisolated(unsafe) private static var swept = false

    /// Marks each temporary folder with the id of the process that made it, so a later scan can tell
    /// a folder still in use from one left behind by a scan that was stopped.
    static let ownerFile = ".gitstrip-owner"
    /// Folders from older versions carry no owner; they are removed once this old.
    static let unownedMaxAge: TimeInterval = 7 * 24 * 3600

    // MARK: Temporary folders

    /// Creates a private temporary folder named `<prefix>-<UUID>` and returns its real path.
    /// The first call in each process also removes folders that stopped scans left behind.
    static func makeFolder(prefix: String) throws -> URL {
        sweepAbandonedOnce()
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = canonicalURL(url)
        try? Data("\(getpid())\n".utf8).write(to: real.appendingPathComponent(ownerFile))
        lock.lock(); folders.insert(real.path); lock.unlock()
        return real
    }

    /// Deletes a folder made by `makeFolder`.
    static func removeFolder(_ url: URL) {
        discard(url)
        lock.lock(); folders.remove(url.path); lock.unlock()
    }

    /// Renames a temporary folder to `GitStrip-deleting-…`, then deletes it. If the deletion fails part-way
    /// (its owner file may already be gone), the name still tells the next scan to finish the job.
    @discardableResult
    static func discard(_ url: URL) -> Bool {
        let doomed = url.deletingLastPathComponent().appendingPathComponent("GitStrip-deleting-\(UUID().uuidString)")
        if rename(url.path, doomed.path) == 0 { return forceRemove(doomed) }
        return forceRemove(url)
    }

    /// Deletes a folder even when it holds read-only folders, as extracted archives often do (a system
    /// image's `proc`, or a package whose folders are 0555): nothing can be deleted from inside those
    /// until they are writable again. Symbolic links are never followed.
    @discardableResult
    static func forceRemove(_ url: URL) -> Bool {
        let fm = FileManager.default
        if (try? fm.removeItem(at: url)) != nil { return true }
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else { return false }
        chmod(url.path, 0o700)
        if let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                      options: [], errorHandler: { _, _ in true }) {
            for case let item as URL in walker {
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isDirectory == true, values?.isSymbolicLink != true { chmod(item.path, 0o700) }
            }
        }
        return (try? fm.removeItem(at: url)) != nil
    }

    private static func sweepAbandonedOnce() {
        lock.lock()
        let first = !swept
        swept = true
        lock.unlock()
        // Before the scan, not beside it: a short scan (an editor's, or CI's) would exit first.
        if first { sweepAbandoned() }
    }

    /// Removes `GitStrip-…` temporary folders whose scan is no longer running: the process named in the
    /// folder has gone, or (for folders from older versions, which name none) it is over a week old.
    /// Folders of scans still running, in this or another process, are left alone.
    @discardableResult
    static func sweepAbandoned(in directory: URL = FileManager.default.temporaryDirectory, now: Date = Date()) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        var removed: [String] = []
        for name in names where name.hasPrefix("GitStrip-") {
            let folder = directory.appendingPathComponent(name, isDirectory: true)
            guard let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else { continue }
            let abandoned: Bool
            if name.hasPrefix("GitStrip-deleting-") {
                abandoned = true
            } else if let text = try? String(contentsOf: folder.appendingPathComponent(ownerFile), encoding: .utf8) {
                guard let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { continue }
                abandoned = pid != getpid() && kill(pid, 0) != 0 && errno == ESRCH
            } else {
                abandoned = now.timeIntervalSince(values.contentModificationDate ?? now) > unownedMaxAge
            }
            if abandoned, discard(folder) { removed.append(name) }
        }
        return removed
    }

    // MARK: Helper programs

    /// Remembers a started helper program, so it can be stopped if the scan is interrupted.
    static func track(_ process: Process) {
        lock.lock(); processes[ObjectIdentifier(process)] = process; lock.unlock()
    }

    static func untrack(_ process: Process) {
        lock.lock(); processes[ObjectIdentifier(process)] = nil; lock.unlock()
    }

    /// Stops every helper program this process started and deletes its temporary folders.
    /// For an interrupted scan (Ctrl+C), just before it exits.
    public static func abandonAll() {
        lock.lock()
        let running = Array(processes.values)
        let paths = Array(folders)
        processes = [:]
        folders = []
        lock.unlock()
        for process in running where process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        for path in paths { discard(URL(fileURLWithPath: path)) }
    }
}

/// What the scan is doing right now. Each long step (opening an archive, checking a folder's files,
/// reading a repository's history) is noted while it runs, so `gitstrip-scan` can say what it is busy
/// with when a step takes a while.
public enum ScanActivity {
    public struct Step: Sendable {
        public let text: String
        public let started: Date
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var steps: [Int: Step] = [:]
    nonisolated(unsafe) private static var nextID = 0

    /// Runs `body`, noted as `text` while it runs.
    static func during<T>(_ text: @autoclosure () -> String, _ body: () throws -> T) rethrows -> T {
        let step = Step(text: text(), started: Date())
        lock.lock()
        let id = nextID
        nextID += 1
        steps[id] = step
        lock.unlock()
        defer { lock.lock(); steps[id] = nil; lock.unlock() }
        return try body()
    }

    /// The steps running now, the longest-running first.
    public static var current: [Step] {
        lock.lock(); defer { lock.unlock() }
        return steps.sorted { $0.key < $1.key }.map(\.value)
    }
}
