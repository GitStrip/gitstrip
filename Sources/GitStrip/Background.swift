import os
import AppKit
import CoreServices
import GitStripCore
import ServiceManagement
import UserNotifications

/// Watches Downloads (and optionally the Desktop) for new archives, and for folders that a browser
/// unpacked by itself (Safari's "Open safe files after downloading" does this with zips), and hands
/// each one to GitStrip once it has finished downloading.
@Observable
@MainActor
final class DownloadsWatcher {
    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "watchDownloads"); restart() }
    }
    var watchDesktop: Bool {
        didSet { UserDefaults.standard.set(watchDesktop, forKey: "watchDesktop"); restart() }
    }
    var notifyClean: Bool {
        didSet { UserDefaults.standard.set(notifyClean, forKey: "notifyClean") }
    }
    private(set) var isRunning = false
    /// Watched folders macOS will not let GitStrip read (Files and Folders access refused).
    private(set) var unreadable: [URL] = []
    var onItem: ((URL) -> Void)?

    private var stream: FSEventStreamRef?
    /// Paths being watched for their download to finish: last size and modification date seen.
    private var settling: [String: (size: Int64, modified: Date, checks: Int)] = [:]
    /// Items already handed over (path + size + date), so one download is checked once.
    private var handled: Set<String> = []
    /// Paths GitStrip put there itself (restored originals, saved copies): never re-held.
    private var ignored: Set<String> = []

    static let partialSuffixes = [".crdownload", ".download", ".part", ".partial", ".opdownload", ".tmp", ".filepart", ".!ut"]

    init() {
        let d = UserDefaults.standard
        isEnabled = d.object(forKey: "watchDownloads") as? Bool ?? true
        watchDesktop = d.object(forKey: "watchDesktop") as? Bool ?? false
        notifyClean = d.object(forKey: "notifyClean") as? Bool ?? false
    }

    var folders: [URL] {
        let fm = FileManager.default
        // For testing: GITSTRIP_WATCH_DIR replaces Downloads and the Desktop.
        if let override = ProcessInfo.processInfo.environment["GITSTRIP_WATCH_DIR"], !override.isEmpty {
            return [canonicalURL(URL(fileURLWithPath: override, isDirectory: true))]
        }
        var result = fm.urls(for: .downloadsDirectory, in: .userDomainMask)
        if watchDesktop { result += fm.urls(for: .desktopDirectory, in: .userDomainMask) }
        return result.map(canonicalURL)
    }

    func ignore(_ url: URL) { ignored.insert(comparablePath(url)) }

    func restart() {
        stop()
        if isEnabled { start() }
    }

    func start() {
        guard stream == nil else { return }
        let paths = folders.map(\.path) as CFArray
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<DownloadsWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] ?? []
            let flagList = (0..<count).map { flags[$0] }
            MainActor.assumeIsolated { watcher.received(paths, flagList) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
        isRunning = true
        // FSEvents reports new files without asking macOS for access, so the "GitStrip would like to
        // access files in your Downloads folder" prompt would otherwise appear only when the first
        // download is opened, after it has arrived. Ask now instead. On first launch this waits for
        // the welcome guide's page that explains it (WelcomeView calls checkAccess()).
        if UserDefaults.standard.bool(forKey: "welcomeShown") { checkAccess() }
    }

    /// Lists each watched folder, which makes macOS ask for access if it has not been decided yet,
    /// and records the folders GitStrip cannot read. Runs off the main thread: the prompt waits for an answer.
    func checkAccess() {
        guard isEnabled else { unreadable = []; return }
        let folders = self.folders
        Task.detached(priority: .userInitiated) {
            let refused = folders.filter { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) == nil }
            await MainActor.run { self.unreadable = refused }
        }
    }

    /// After a refusal, notices when access is turned on in System Settings.
    func recheckIfRefused() { if !unreadable.isEmpty { checkAccess() } }

    static let filesAndFoldersSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
        isRunning = false
        unreadable = []
    }

    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        let roots = Set(folders.map { comparablePath($0) })
        for (path, flag) in zip(paths, flags) {
            let url = URL(fileURLWithPath: path)
            // Only items directly inside a watched folder: that is where browsers and chat apps save.
            guard roots.contains(comparablePath(url.deletingLastPathComponent())) else { continue }
            let interesting = flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed
                                            | kFSEventStreamEventFlagItemModified) != 0
            guard interesting, FileManager.default.fileExists(atPath: path) else { continue }
            consider(url)
        }
    }

    private func consider(_ url: URL) {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        guard !name.hasPrefix("."), !DownloadsWatcher.partialSuffixes.contains(where: lower.hasSuffix),
              !ignored.contains(comparablePath(url)), settling[url.path] == nil else { return }
        settling[url.path] = (-1, .distantPast, 0)
        checkSettled(url)
    }

    /// Waits until the item has stopped changing for two seconds (downloads arrive in pieces).
    private func checkSettled(_ url: URL) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            let fm = FileManager.default
            guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { settling[url.path] = nil; return }
            let isDir = attrs[.type] as? FileAttributeType == .typeDirectory
            let size = isDir ? folderSize(url) : ((attrs[.size] as? NSNumber)?.int64Value ?? 0)
            let modified = attrs[.modificationDate] as? Date ?? .distantPast
            let previous = settling[url.path] ?? (-1, .distantPast, 0)
            if (size != previous.size || modified != previous.modified) && previous.checks < 900 {
                settling[url.path] = (size, modified, previous.checks + 1)
                checkSettled(url)
                return
            }
            settling[url.path] = nil
            let key = "\(url.path)|\(size)|\(modified.timeIntervalSince1970)"
            guard !handled.contains(key) else { return }
            if isDir ? folderLooksLikeAProject(url) : (ArchiveTool.isArchive(url) || ArchiveTool.looksLikeArchive(url)) {
                handled.insert(key)
                onItem?(url)
            }
        }
    }

    private func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0, count = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [], errorHandler: { _, _ in true })
        while let item = e?.nextObject() as? URL, count < 50_000 {
            total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            count += 1
        }
        return total + Int64(count)
    }

    /// A new folder is worth checking if it holds a git folder or any editor/AI/tool settings near the top.
    private func folderLooksLikeAProject(_ url: URL) -> Bool {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [],
                                                     errorHandler: { _, _ in true }) else { return false }
        var seen = 0
        while let item = e.nextObject() as? URL, seen < 20_000 {
            seen += 1
            if e.level > 4 { e.skipDescendants(); continue }
            let name = item.lastPathComponent
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if name.lowercased() == ".git" || ToolRule.match(name: name, isDirectory: isDir) != nil
                || Scanner.projectHookFolders.contains(name.lowercased()) || ArchiveTool.isArchive(item) {
                return true
            }
        }
        return false
    }
}

private let log = Logger(subsystem: "com.district5.gitstrip", category: "notifications")

/// Posts notifications when GitStrip acts in the background. Needs the app bundle (not `swift run`).
@MainActor
enum Notifier {
    static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    static func requestPermission() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            log.notice("Notification permission: \(granted ? "allowed" : "not allowed", privacy: .public) \(error?.localizedDescription ?? "", privacy: .public)")
        }
    }

    /// Whether macOS lets GitStrip show notifications (nil: unknown, or not running as an app bundle).
    static func allowed() async -> Bool? {
        guard available else { return nil }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional: return settings.alertSetting != .disabled
        case .denied: return false
        default: return nil
        }
    }

    /// GitStrip's page in System Settings ▸ Notifications.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.district5.gitstrip")!

    static func post(title: String, body: String, id: String) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["record": id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            if let error { log.error("Notification not posted: \(error.localizedDescription, privacy: .public)") }
        }
    }
}

/// Starts GitStrip at login so the Downloads watcher is always on.
@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
