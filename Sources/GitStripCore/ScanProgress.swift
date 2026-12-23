import Foundation

/// What the scanner is reading right now, for the app's live view of a scan. The scanner writes from
/// its own thread; the app polls `snapshot()` a few times a second. Nothing here affects the scan.
public enum ScanProgress {
    public struct Snapshot: Sendable {
        /// Files read since the last `reset()`.
        public var filesRead: Int = 0
        /// The most recent paths read, oldest first (relative to the folder being scanned).
        public var recent: [String] = []
        /// Paths that matched a rule as they were read (an editor task, a hook folder…), oldest first.
        public var caught: [String] = []
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = Snapshot()
    private static let keep = 14

    public static func reset() {
        lock.lock(); state = Snapshot(); lock.unlock()
    }

    public static func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    static func read(_ path: String) {
        lock.lock()
        state.filesRead += 1
        state.recent.append(path)
        if state.recent.count > keep { state.recent.removeFirst(state.recent.count - keep) }
        lock.unlock()
    }

    static func caught(_ path: String) {
        lock.lock()
        if !state.caught.contains(path) {
            state.caught.append(path)
            if state.caught.count > 40 { state.caught.removeFirst() }
        }
        lock.unlock()
    }
}
