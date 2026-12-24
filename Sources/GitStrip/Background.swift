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
    /// Folders where the person keeps projects (~/Code, say). Code often arrives there by `git clone`
    /// without passing through Downloads. A new repository or archive in one is checked, but never
    /// moved: it may be the person's own work.
    var projectFolders: [URL] {
        didSet {
            UserDefaults.standard.set(projectFolders.map(\.path), forKey: "watchProjectFolders")
            restart()
        }
    }
    private(set) var isRunning = false
    /// Watched folders macOS will not let GitStrip read (Files and Folders access refused).
    private(set) var unreadable: [URL] = []
    /// A new item to check, and whether it is in one of the project folders (rather than Downloads).
    var onItem: ((URL, Bool) -> Void)?

    /// Something on its way that GitStrip will check once it has finished arriving.
    struct Arrival: Equatable {
        var url: URL
        var inProjectFolder: Bool
    }
    /// What is still downloading or being copied, oldest first, so the app can say it is waiting for it.
    private(set) var arriving: [Arrival] = []
    /// Browsers' partial downloads (photo.zip.crdownload) mapped to the name they will end up with.
    private var partials: [String: URL] = [:]

    private var stream: FSEventStreamRef?
    /// Directory-level events for the project folders (cheap even while builds write thousands of files).
    private var projectStream: FSEventStreamRef?
    /// The children of each project folder (and of grouping folders inside them) last seen, to spot new ones.
    private var known: [String: Set<String>] = [:]
    /// Items found in a project folder, still settling.
    private var fromProjects: Set<String> = []
    /// Paths being watched for their download to finish: last size and modification date seen.
    private var settling: [String: (size: Int64, modified: Date, checks: Int)] = [:]
    /// Items already handed over (path, file number, size and date), so one download is checked once.
    private var handled: Set<String> = []
    /// An exemption only covers the file as it was (size, date and file number), so a new download
    /// saved under the same name is checked like any other.
    typealias Fingerprint = FileFingerprint

    /// A malicious file the person moved back from the holding area. GitStrip does not warn about it
    /// again while it is unchanged; the Holding Area lists these so the person can undo that.
    struct MovedBack: Codable, Identifiable, Equatable {
        var path: String
        var name: String
        var reason: String
        var date: Date
        var fingerprint: Fingerprint
        var id: String { path }
    }
    private(set) var movedBack: [MovedBack] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(movedBack), forKey: "movedBack") }
    }
    /// Files GitStrip is about to write (clean copies, exported samples), and when it said so.
    private var pendingWrites: [String: Date] = [:]
    /// Files GitStrip wrote, as they were when written.
    private var written: [String: Fingerprint] = [:]

    static let partialSuffixes = [".crdownload", ".download", ".part", ".partial", ".opdownload", ".tmp", ".filepart", ".!ut"]

    init() {
        let d = UserDefaults.standard
        isEnabled = d.object(forKey: "watchDownloads") as? Bool ?? true
        watchDesktop = d.object(forKey: "watchDesktop") as? Bool ?? false
        notifyClean = d.object(forKey: "notifyClean") as? Bool ?? false
        projectFolders = (d.stringArray(forKey: "watchProjectFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
        movedBack = d.data(forKey: "movedBack").flatMap { try? JSONDecoder().decode([MovedBack].self, from: $0) } ?? []
    }

    /// Common places for projects that exist on this Mac and are not watched yet.
    var suggestedProjectFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let watched = Set(projectFolders.map { comparablePath($0) })
        return ["Code", "Projects", "Developer", "src", "dev", "repos", "GitHub", "git", "workspace", "Sites"]
            .map { home.appendingPathComponent($0, isDirectory: true) }
            .filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
            .filter { !watched.contains(comparablePath($0)) }
    }

    private var projectRoots: [URL] {
        // For testing: GITSTRIP_PROJECT_DIR replaces the chosen project folders.
        let env = ProcessInfo.processInfo.environment
        if let override = env["GITSTRIP_PROJECT_DIR"], !override.isEmpty { return [canonicalURL(URL(fileURLWithPath: override, isDirectory: true))] }
        if env["GITSTRIP_WATCH_DIR"]?.isEmpty == false { return [] }
        return projectFolders.map(canonicalURL)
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

    /// The names of every watched folder besides Downloads: the Desktop when it is on, then the
    /// project folders.
    var otherFolderNames: [String] {
        (watchDesktop ? [FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.lastPathComponent ?? "Desktop"] : [])
            + projectFolders.map(\.lastPathComponent)
    }

    /// GitStrip is about to write this file: do not check the version it writes.
    func expectWrite(_ url: URL) { pendingWrites[comparablePath(url)] = Date() }

    /// GitStrip has just written this file: do not check it while it stays as it is.
    func noteWritten(_ url: URL) {
        pendingWrites[comparablePath(url)] = nil
        if let fingerprint = fingerprint(of: url) { written[comparablePath(url)] = fingerprint }
    }

    /// A write GitStrip expected did not happen: a later download under that name must be checked.
    func cancelWrite(_ url: URL) { pendingWrites[comparablePath(url)] = nil }

    /// The person moved a malicious file back on purpose: do not warn about it again while it is unchanged.
    func noteMovedBack(_ url: URL, reason: String) {
        guard let fingerprint = fingerprint(of: url) else { return }
        let path = comparablePath(url)
        movedBack.removeAll { $0.path == path }
        movedBack.insert(MovedBack(path: path, name: url.lastPathComponent, reason: reason, date: Date(), fingerprint: fingerprint), at: 0)
    }

    /// Stop exempting a moved-back file. The caller checks it again.
    func forgetMovedBack(_ item: MovedBack) { movedBack.removeAll { $0.path == item.path } }

    /// Drops moved-back files that are no longer there.
    func pruneMovedBack() {
        let present = movedBack.filter { FileManager.default.fileExists(atPath: $0.path) }
        if present != movedBack { movedBack = present }
    }

    private func fingerprint(of url: URL) -> Fingerprint? { FileFingerprint.of(url) }

    /// Whether a settled item is one GitStrip should leave alone: a file it wrote, or one the person
    /// moved back, each only while unchanged. A changed one loses its exemption.
    private func exempt(_ url: URL, _ current: Fingerprint) -> Bool {
        let path = comparablePath(url)
        // An expected write left over from a save that never happened must not exempt a later download.
        if let when = pendingWrites.removeValue(forKey: path), Date().timeIntervalSince(when) < 600 {
            written[path] = current
            return true
        }
        if let known = written[path] {
            if known == current { return true }
            written[path] = nil
        }
        if let index = movedBack.firstIndex(where: { $0.path == path }) {
            if movedBack[index].fingerprint == current { return true }
            // Saved by 2.4.4, before file numbers were kept: still the person's choice if size and date
            // match, so take the file number from now on rather than warn about it again.
            let saved = movedBack[index].fingerprint
            if saved.file == nil, saved.size == current.size, saved.modified == current.modified {
                movedBack[index].fingerprint.file = current.file
                return true
            }
            movedBack.remove(at: index)
        }
        return false
    }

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
        startProjectStream()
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
        let folders = self.folders + self.projectRoots
        Task.detached(priority: .userInitiated) {
            let refused = folders.filter { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) == nil }
            await MainActor.run { self.unreadable = refused }
        }
    }

    /// After a refusal, notices when access is turned on in System Settings.
    func recheckIfRefused() { if !unreadable.isEmpty { checkAccess() } }

    static let filesAndFoldersSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    private func startProjectStream() {
        let roots = projectRoots
        guard projectStream == nil, !roots.isEmpty else { return }
        known = [:]
        for root in roots { snapshot(root, depth: 0) }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, rawPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DownloadsWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] ?? []
            MainActor.assumeIsolated { watcher.projectFoldersChanged(paths) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes)
        guard let s = FSEventStreamCreate(nil, callback, &context, roots.map(\.path) as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        projectStream = s
    }

    /// Records a folder's children. A child folder that is not itself a repository (an organisation
    /// folder such as ~/Code/acme) is recorded too, so a repository cloned into it is noticed.
    private func snapshot(_ folder: URL, depth: Int) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        known[comparablePath(folder)] = Set(names)
        guard depth == 0 else { return }
        for name in names where !name.hasPrefix(".") {
            let child = folder.appendingPathComponent(name, isDirectory: true)
            if isGroupingFolder(child) { snapshot(child, depth: 1) }
        }
    }

    private func isGroupingFolder(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        let markers = [".git", "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "composer.json", "build.gradle", "pom.xml", "Package.swift"]
        return !markers.contains { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    private func projectFoldersChanged(_ paths: [String]) {
        let roots = Set(projectRoots.map { comparablePath($0) })
        for path in Set(paths.map { comparablePath(URL(fileURLWithPath: $0, isDirectory: true)) }) {
            guard let before = known[path] else { continue }   // only project folders and grouping folders
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            guard let now = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            known[path] = Set(now)
            for name in Set(now).subtracting(before) where !name.hasPrefix(".") {
                let item = folder.appendingPathComponent(name)
                if roots.contains(path), isGroupingFolder(item) { snapshot(item, depth: 1) }
                fromProjects.insert(item.path)
                consider(item)
            }
        }
    }

    func stop() {
        if let p = projectStream {
            FSEventStreamStop(p)
            FSEventStreamInvalidate(p)
            FSEventStreamRelease(p)
            projectStream = nil
            known = [:]
        }
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
        isRunning = false
        unreadable = []
        arriving = []
        partials = [:]
    }

    private func setArriving(_ url: URL, _ on: Bool, inProjectFolder: Bool = false) {
        let present = arriving.contains { $0.url.path == url.path }
        if on, !present { arriving.append(Arrival(url: url, inProjectFolder: inProjectFolder)) }
        if !on, present { arriving.removeAll { $0.url.path == url.path } }
    }

    /// A browser writes to a temporary name (.crdownload, .part, .download) and renames it when the
    /// download finishes; while that file exists, the archive it will become is on its way.
    private func notePartial(_ url: URL) {
        let lower = url.lastPathComponent.lowercased()
        guard let suffix = DownloadsWatcher.partialSuffixes.first(where: lower.hasSuffix) else { return }
        let final = URL(fileURLWithPath: String(url.path.dropLast(suffix.count)))
        guard ArchiveTool.isArchive(final) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            partials[url.path] = final
            setArriving(final, true)
        } else if partials.removeValue(forKey: url.path) != nil, settling[final.path] == nil {
            setArriving(final, false)
        }
    }

    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        let roots = Set(folders.map { comparablePath($0) })
        for (path, flag) in zip(paths, flags) {
            let url = URL(fileURLWithPath: path)
            // Items directly inside a watched folder (where browsers save), and files one folder down
            // (where chat apps save: ~/Downloads/Telegram Desktop/, for example).
            let parent = url.deletingLastPathComponent()
            let isFile = flag & UInt32(kFSEventStreamEventFlagItemIsFile) != 0
            guard roots.contains(comparablePath(parent))
                    || (isFile && roots.contains(comparablePath(parent.deletingLastPathComponent()))) else { continue }
            let interesting = flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed
                                            | kFSEventStreamEventFlagItemModified) != 0
            notePartial(url)
            guard interesting, FileManager.default.fileExists(atPath: path) else { continue }
            consider(url)
        }
        // A cancelled download can vanish without an event that names it.
        for (partial, final) in partials where !FileManager.default.fileExists(atPath: partial) {
            partials[partial] = nil
            if settling[final.path] == nil { setArriving(final, false) }
        }
    }

    private func consider(_ url: URL) {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        guard !name.hasPrefix("."), !DownloadsWatcher.partialSuffixes.contains(where: lower.hasSuffix),
              settling[url.path] == nil else { return }
        settling[url.path] = (-1, .distantPast, 0)
        // An archive is shown as on its way at once; a new folder only once it is still growing after
        // the first look, so making an empty folder does not flash a message.
        if ArchiveTool.isArchive(url) { setArriving(url, true, inProjectFolder: fromProjects.contains(url.path)) }
        checkSettled(url)
    }

    /// Waits until the item has stopped changing for two seconds (downloads arrive in pieces).
    private func checkSettled(_ url: URL) {
        Task {
            try? await Task.sleep(for: .seconds(2))
            let fm = FileManager.default
            guard let attrs = try? fm.attributesOfItem(atPath: url.path), let print = FileFingerprint.of(url) else {
                settling[url.path] = nil
                setArriving(url, false)
                return
            }
            let isDir = attrs[.type] as? FileAttributeType == .typeDirectory
            let size = print.size
            let modified = Date(timeIntervalSince1970: print.modified)
            let previous = settling[url.path] ?? (-1, .distantPast, 0)
            if (size != previous.size || modified != previous.modified) && previous.checks < 900 {
                settling[url.path] = (size, modified, previous.checks + 1)
                if isDir && previous.checks >= 1 { setArriving(url, true, inProjectFolder: fromProjects.contains(url.path)) }
                checkSettled(url)
                return
            }
            // git clone makes the folder and its .git first, then can sit unchanged for seconds while the
            // server prepares the download. Checked only then, the repository would look empty and nothing
            // would look at it again once the files arrived. Check it as it is (a folder made to look like a
            // clone must not delay its check), then keep watching until the clone has finished.
            if isDir && previous.checks < 900 && CloneProgress.isCloning(url) {
                handOver(url, print, isDir: true, inProjects: fromProjects.contains(url.path))
                settling[url.path] = (size, modified, previous.checks + 1)
                checkSettled(url)
                return
            }
            settling[url.path] = nil
            setArriving(url, false)
            handOver(url, print, isDir: isDir, inProjects: fromProjects.remove(url.path) != nil)
        }
    }

    /// Hands a settled item to GitStrip, once for each version of it, unless it is exempt or not worth checking.
    private func handOver(_ url: URL, _ print: FileFingerprint, isDir: Bool, inProjects: Bool) {
        let key = "\(url.path)|\(print.file ?? 0)|\(print.size)|\(print.modified)"
        guard !handled.contains(key) else { return }
        guard !exempt(url, print) else { return }
        if isDir ? folderLooksLikeAProject(url, archivesAtTop: inProjects) : (ArchiveTool.isArchive(url) || ArchiveTool.looksLikeArchive(url)) {
            handled.insert(key)
            onItem?(url, inProjects)
        }
    }

    /// A new folder is worth checking if it holds a git folder or any editor/AI/tool settings near the top.
    /// In Downloads, archives directly inside a new folder do not count: that is a chat app's download
    /// folder (~/Downloads/Telegram Desktop), and each archive in it is checked, and moved, on its own.
    private func folderLooksLikeAProject(_ url: URL, archivesAtTop: Bool) -> Bool {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [],
                                                     errorHandler: { _, _ in true }) else { return false }
        var seen = 0
        while let item = e.nextObject() as? URL {
            seen += 1
            // Too big to look through: check it rather than assume it is not a project. Thousands of
            // filler files ahead of the .vscode folder must not hide it.
            if seen > 20_000 { return true }
            if e.level > 4 { e.skipDescendants(); continue }
            let name = item.lastPathComponent
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if name.lowercased() == ".git" || ToolRule.match(name: name, isDirectory: isDir) != nil
                || Scanner.projectHookFolders.contains(name.lowercased())
                || (ArchiveTool.isArchive(item) && (archivesAtTop || e.level > 1)) {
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
