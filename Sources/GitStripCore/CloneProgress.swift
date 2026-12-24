import Foundation

/// Whether a folder is a repository that git is still cloning into.
///
/// git clone makes the folder and an almost empty .git first, then waits for the server, which can
/// take several seconds for a large repository (or as long as a hostile server likes). A folder
/// watcher that waits only for the folder to stop changing would check it at that point, find
/// nothing, and never look again once the files arrive.
public enum CloneProgress {
    public static func isCloning(_ folder: URL) -> Bool {
        let fm = FileManager.default
        let git = folder.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: git.path, isDirectory: &isDir), isDir.boolValue else { return false }
        // Locks git holds while it writes refs and the index (during the checkout at the end).
        for lock in ["index.lock", "HEAD.lock", "shallow.lock", "packed-refs.lock", "config.lock"]
        where fm.fileExists(atPath: git.appendingPathComponent(lock).path) {
            return true
        }
        // A pack still being received or indexed.
        let packs = (try? fm.contentsOfDirectory(atPath: git.appendingPathComponent("objects/pack").path)) ?? []
        if packs.contains(where: { $0.hasPrefix("tmp_") }) { return true }
        // No index yet, and HEAD names a branch that does not exist yet: the fetch has not finished.
        guard !fm.fileExists(atPath: git.appendingPathComponent("index").path) else { return false }
        let head = (try? String(contentsOf: git.appendingPathComponent("HEAD"), encoding: .utf8)) ?? ""
        guard head.hasPrefix("ref: ") else { return false }
        let ref = head.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        if fm.fileExists(atPath: git.appendingPathComponent(ref).path) { return false }
        let packed = (try? String(contentsOf: git.appendingPathComponent("packed-refs"), encoding: .utf8)) ?? ""
        return !packed.split(separator: "\n").contains { $0.hasSuffix(" " + ref) }
    }
}
