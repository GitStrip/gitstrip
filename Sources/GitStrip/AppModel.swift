import AppKit
import GitStripCore
import SwiftUI
import UniformTypeIdentifiers

enum Decision {
    case strip
    case keep
}

struct DoneSummary {
    let outputURL: URL
    let isFolder: Bool
    let removed: [String]
    let kept: [String]
    let notes: [String]
    /// Strippable items found when the result was opened again from scratch, excluding ones the user kept.
    let unexpectedRemaining: [String]
    let keptStillPresent: Int
}

/// Where a scan came from. Files found by the Downloads watcher are scanned without being asked.
enum ScanOrigin: Equatable {
    case user
    case watcher
}

/// A scan finished in the background while the window was busy with something else.
struct PendingDetection: Identifiable {
    let id = UUID()
    let workspace: Workspace
    let report: ScanReport
    let record: EvidenceRecord
    let held: Quarantine.Item?
    let originalURL: URL
}

struct RecentCheck: Identifiable {
    let id = UUID()
    let name: String
    let date: Date
    let malicious: Bool
}

@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()

    enum Phase: Equatable {
        case idle
        case working(String)
        case results
        case done
        case failed(String)
    }

    /// The pages in the sidebar.
    enum Page: String, CaseIterable, Identifiable {
        case check, holding, evidence, incident, macCheck, rules
        var id: String { rawValue }
        var title: String {
            switch self {
            case .check: return loc("Check")
            case .holding: return loc("Holding Area")
            case .evidence: return loc("Evidence")
            case .incident: return loc("Already ran it?")
            case .macCheck: return loc("Check This Mac")
            case .rules: return loc("What GitStrip checks")
            }
        }
    }

    var phase: Phase = .idle {
        // A check in progress or its results always bring the Check page forward.
        didSet { if phase != .idle && page != .check { page = .check } }
    }
    var isDropTargeted = false
    var page: Page = .check
    /// These used to open sheets; they now switch the sidebar page, so menus and buttons keep working.
    var showIncidentHelp: Bool {
        get { page == .incident }
        set { if newValue { page = .incident } }
    }
    /// An archive you opened that could not be read safely; offered a move to the holding area.
    var unreadableURL: URL?
    /// Where the person lives, for "where to report" (a ReportingRegion id). Remembered between launches.
    var reportingRegionID: String = UserDefaults.standard.string(forKey: "reportingRegion") ?? ReportingRegion.defaultID() {
        didSet { UserDefaults.standard.set(reportingRegionID, forKey: "reportingRegion") }
    }
    /// How long evidence and held originals are kept (see Retention).
    var retentionDays: Int = Retention.days {
        didSet { Retention.days = retentionDays }
    }
    var showRules: Bool {
        get { page == .rules }
        set { if newValue { page = .rules } }
    }
    var showLinkCheck = false
    var showMacCheck: Bool {
        get { page == .macCheck }
        set { if newValue { page = .macCheck } }
    }
    var showWelcome = !UserDefaults.standard.bool(forKey: "welcomeShown")
    /// A newer GitStrip, if the update feed names one.
    /// The private folder a link was downloaded into, removed on Start Over.
    private var fetchedFolder: URL?
    /// The cleaned project to open in a sandbox (shows SandboxView).
    var sandboxProject: URL?
    var showEvidence: Bool {
        get { page == .evidence }
        set { if newValue { page = .evidence } }
    }
    var showHeldNotice = false
    /// Whether macOS lets GitStrip post notifications (nil when unknown).
    private(set) var notificationsAllowed: Bool?
    func refreshNotificationPermission() {
        Task { notificationsAllowed = await Notifier.allowed() }
    }
    /// A held-file notice waiting for another sheet to close: macOS shows one sheet at a time, and a
    /// second one requested while the first is open would never appear.
    var heldNoticeWaiting = false
    var anyOtherSheetOpen: Bool {
        showReportForm || sandboxProject != nil || showLinkCheck || showWelcome
    }
    /// Shows the held notice now, or as soon as the open sheet closes.
    func presentHeldNotice() {
        if anyOtherSheetOpen { heldNoticeWaiting = true } else { showHeldNotice = true }
    }
    func otherSheetsChanged() {
        guard heldNoticeWaiting, !anyOtherSheetOpen else { return }
        heldNoticeWaiting = false
        // Let the closing sheet finish its animation first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.showHeldNotice = true }
    }
    var showReportForm = false
    private(set) var workspace: Workspace?
    private(set) var report: ScanReport?
    var decisions: [UUID: Decision] = [:]
    var selectedID: UUID?
    private(set) var done: DoneSummary?
    /// The evidence record for the current scan, saved as soon as the scan finishes.
    private(set) var record: EvidenceRecord?
    /// The original file, if GitStrip moved it to the holding area.
    private(set) var held: Quarantine.Item?
    /// Where the scanned item was when it was opened (it may have been moved since).
    private(set) var originalURL: URL?
    private(set) var origin: ScanOrigin = .user
    /// Detections made in the background, waiting to be looked at.
    private(set) var pending: [PendingDetection] = []
    /// Recent things the watcher checked, newest first, for the menu bar.
    private(set) var recentChecks: [RecentCheck] = []

    let evidence = EvidenceStore()
    let quarantine = Quarantine()
    let watcher = DownloadsWatcher()
    /// Set by the scene so model code can bring the main window back after it was closed.
    var openMainWindow: (() -> Void)?

    var source: URL? { originalURL ?? workspace?.source }

    var selectedFinding: Finding? {
        guard let id = selectedID else { return nil }
        return report?.findings.first { $0.id == id }
    }

    var toStrip: [Finding] { report?.strippable.filter { decisions[$0.id] != .keep } ?? [] }
    var toKeep: [Finding] { report?.strippable.filter { decisions[$0.id] == .keep } ?? [] }
    var isMalicious: Bool { report.map(Quarantine.isMalicious) ?? false }

    private var isBusy: Bool {
        switch phase {
        case .working, .results: return true
        default: return false
        }
    }

    // MARK: - Opening

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = loc("Choose an archive or folder to check")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// Scans a file or folder the person chose (or dropped). Archives judged malicious are moved
    /// to the holding area straight away.
    func open(_ url: URL) {
        if !url.isFileURL { openLink(url.absoluteString, ref: nil); return }
        if case .working = phase { return }
        reset(showNext: false)
        origin = .user
        originalURL = url
        phase = .working(loc("Opening \(url.lastPathComponent) and every archive inside it…"))
        Task {
            do {
                let result = try await AppModel.scan(url, quarantine: quarantine, evidence: evidence, holdFolders: false)
                show(result, originalURL: url)
            } catch {
                // Offer to move it out of the way, as for archives that cannot be opened: one may be made
                // too big to check so that the person extracts it another way.
                if let e = error as? GitStripError, e.isUnreadableArchive || e.isOverLimits { unreadableURL = url }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    /// Downloads a repository snapshot (or the file a direct link points to) and checks it. Nothing is
    /// cloned and git is never run. `checkOtherBranches` is false when the person asked for one branch
    /// from a result's list of unchecked branches: they want that branch, quickly.
    func openLink(_ text: String, ref: String?, checkOtherBranches: Bool = true) {
        if case .working = phase { return }
        let target: RemoteFetch.Target
        do { target = try RemoteFetch.target(for: text, ref: ref) } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        reset(showNext: false)
        origin = .user
        let path = String(target.original.path.dropFirst())
        let downloading: String
        if target.host == .direct {
            downloading = target.download.host.map { loc("Downloading \($0)…") } ?? loc("Downloading the link…")
        } else if let ref = target.ref {
            downloading = loc("Downloading \(path) (\(ref))…")
        } else {
            downloading = loc("Downloading \(path) (default branch)…")
        }
        phase = .working(downloading)
        Task {
            do {
                let file = try await RemoteFetch.download(target)
                fetchedFolder = file.deletingLastPathComponent()
                watcher.noteWritten(file)
                // The scam often hinges on another branch ("now git checkout docs"), so check them all.
                var others: [Finding] = []
                if checkOtherBranches {
                    phase = .working(loc("Checking the repository's other branches…"))
                    others = await RemoteFetch.otherBranchFindings(target, progress: { message in
                        Task { @MainActor [weak self] in self?.phase = .working(message) }
                    })
                }
                phase = .working(loc("Checking \(file.lastPathComponent) and every archive inside it…"))
                let result = try await AppModel.scan(file, quarantine: quarantine, evidence: evidence, holdFolders: false,
                                                     fetchedFrom: target.original.absoluteString, fetchedRef: target.ref,
                                                     extraFindings: others)
                show(result, originalURL: file)
                if target.host != .direct {
                    if !checkOtherBranches, let ref = target.ref {
                        linkNote = loc("This is a snapshot of \(ref) without git history, so it has no git hooks of its own. GitStrip checked its code for editor tasks, package scripts and hidden code. Only this branch was checked this time.")
                    } else if let ref = target.ref {
                        linkNote = loc("This is a snapshot of \(ref) without git history, so it has no git hooks of its own. GitStrip checked its code for editor tasks, package scripts and hidden code, and checked the repository's other branches the same way (see \"Risky content on other branches\" if any of them hold something). The cleaned copy is of \(ref) only.")
                    } else {
                        linkNote = loc("This is a snapshot of the default branch without git history, so it has no git hooks of its own. GitStrip checked its code for editor tasks, package scripts and hidden code, and checked the repository's other branches the same way (see \"Risky content on other branches\" if any of them hold something). The cleaned copy is of the default branch only.")
                    }
                }
            } catch {
                phase = .failed(loc("Could not check the link: \(error.localizedDescription)"))
            }
        }
    }

    /// Shown with results that came from a repository link.
    var linkNote: String?

    /// Items waiting for an automatic check, and the one being checked now: shown at the foot of the
    /// sidebar and in the menu bar, so a download is never checked out of sight.
    private(set) var backgroundQueue: [URL] = []
    private(set) var backgroundChecking: URL?
    private var backgroundRunning = false
    /// Automatic checks extract less than files you open yourself.
    static let backgroundByteLimit: Int64 = 2 * 1024 * 1024 * 1024

    /// Called by the Downloads watcher for a new archive (or a folder a browser just unpacked).
    /// Checks run one at a time.
    /// Undoes "move it back": GitStrip checks the file again now, and warns about it as it would a new download.
    func checkAgain(_ item: DownloadsWatcher.MovedBack) {
        watcher.forgetMovedBack(item)
        let url = URL(fileURLWithPath: item.path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        scanInBackground(url)
    }

    func scanInBackground(_ url: URL, inProjectFolder: Bool = false) {
        guard !backgroundQueue.contains(url) else { return }
        if inProjectFolder { projectFolderItems.insert(url) }
        backgroundQueue.append(url)
        runBackgroundQueue()
    }
    /// Items from the person's project folders: folders among them are checked but never moved.
    private var projectFolderItems: Set<URL> = []

    private func runBackgroundQueue() {
        guard !backgroundRunning, !backgroundQueue.isEmpty else { return }
        backgroundRunning = true
        let url = backgroundQueue.removeFirst()
        backgroundChecking = url
        Task {
            await backgroundScan(url)
            backgroundChecking = nil
            backgroundRunning = false
            runBackgroundQueue()
        }
    }

    private func backgroundScan(_ url: URL) async {
        let inProjects = projectFolderItems.remove(url) != nil
        do {
                let result = try await AppModel.scan(url, quarantine: quarantine, evidence: evidence, holdFolders: !inProjects,
                                                     byteLimit: AppModel.backgroundByteLimit)
                let malicious = Quarantine.isMalicious(result.report)
                recentChecks.insert(RecentCheck(name: url.lastPathComponent, date: Date(), malicious: malicious), at: 0)
                if recentChecks.count > 10 { recentChecks.removeLast() }
                if malicious && result.held == nil {
                    Notifier.post(title: loc("Code that runs by itself in \(url.lastPathComponent)"),
                                  body: loc("Do not open it, run git or install anything in it yet. Click to see what GitStrip found."),
                                  id: result.record.id)
                } else if malicious {
                    Notifier.post(title: loc("Malicious file moved out of \(url.deletingLastPathComponent().lastPathComponent)"),
                                  body: loc("\(url.lastPathComponent) contains code that would run on your Mac. GitStrip moved it to its holding area. Click to review it."),
                                  id: result.record.id)
                }
                if malicious {
                    if isBusy {
                        pending.append(PendingDetection(workspace: result.workspace, report: result.report, record: result.record,
                                                        held: result.held, originalURL: url))
                    } else {
                        reset(showNext: false)
                        origin = .watcher
                        show(result, originalURL: url)
                        bringToFront()
                    }
                } else {
                    result.workspace.cleanUp()
                    if watcher.notifyClean {
                        let found = result.report.findings.isEmpty ? loc("Nothing found that runs on its own.")
                            : loc("\(result.report.findings.count) lower-risk item(s). Drop it on GitStrip to review before using it.")
                        Notifier.post(title: loc("Checked \(url.lastPathComponent)"), body: found, id: result.record.id)
                    }
                }
            } catch let error as GitStripError where error.isUnreadableArchive || (error.isOverLimits && Workspace.isOutsizedOnPurpose(url)) {
                // A download that GitStrip's extractor refuses may still open in Archive Utility — and
                // breaking scanners is exactly what a crafted archive would try. Move it out of the way.
                let reason = loc("GitStrip could not open it safely: \(error.localizedDescription)")
                if let item = try? quarantine.hold(url, id: UUID().uuidString, reason: reason) {
                    recentChecks.insert(RecentCheck(name: loc("\(url.lastPathComponent) (unreadable — moved)"), date: Date(), malicious: true), at: 0)
                    Notifier.post(title: loc("Moved \(url.lastPathComponent) to the holding area"),
                                  body: loc("GitStrip could not open it safely. Archives built to break scanners often still open in Archive Utility, so do not extract it another way."),
                                  id: item.id)
                    if !isBusy {
                        reset(showNext: false)
                        phase = .failed(Self.unreadableMessage(name: url.lastPathComponent, error: error, moved: true))
                        bringToFront()
                    }
                } else {
                    unreadableNotice(url, error)
                }
            } catch {
                unreadableNotice(url, error)
            }
    }

    func holdUnreadable() {
        guard let url = unreadableURL else { return }
        do {
            _ = try quarantine.hold(url, id: UUID().uuidString, reason: loc("GitStrip could not open it safely."))
            unreadableURL = nil
            phase = .failed(Self.unreadableMessage(name: url.lastPathComponent, error: GitStripError.archiveTool(loc("could not be opened safely.")), moved: true))
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func unreadableMessage(name: String, error: Error, moved: Bool) -> String {
        var text = loc("\(name): \(error.localizedDescription)")
        if moved {
            text += "\n\n" + loc("GitStrip moved it to its holding area (Evidence ▸ Holding area), where it is deleted after \(Retention.label(Retention.days)). An archive that cannot be opened safely may have been built to slip past scanners while still opening in Archive Utility or unzip. Do not extract it another way.")
        }
        return text
    }

    private func unreadableNotice(_ url: URL, _ error: Error) {
        recentChecks.insert(RecentCheck(name: loc("\(url.lastPathComponent) (could not be checked)"), date: Date(), malicious: false), at: 0)
        let tooBig: Bool = { if case GitStripError.overLimits = error { return true }; return false }()
        Notifier.post(title: tooBig ? loc("\(url.lastPathComponent) is too large to check automatically") : loc("Could not check \(url.lastPathComponent)"),
                      body: tooBig ? loc("Drop it on GitStrip to check it before extracting it.") : loc("Treat it as unsafe until you have checked it: \(error.localizedDescription)"),
                      id: UUID().uuidString)
    }

    struct ScanResult: @unchecked Sendable {
        let workspace: Workspace
        let report: ScanReport
        let record: EvidenceRecord
        let held: Quarantine.Item?
    }

    /// Opens, scans, records and (if malicious) holds — all off the main thread.
    nonisolated static func scan(_ url: URL, quarantine: Quarantine, evidence: EvidenceStore, holdFolders: Bool,
                                 byteLimit: Int64 = Workspace.maxDeclaredBytes,
                                 fetchedFrom: String? = nil, fetchedRef: String? = nil,
                                 extraFindings: [Finding] = []) async throws -> ScanResult {
        try await Task.detached(priority: .userInitiated) {
            ScanProgress.reset()
            let workspace = try Workspace(source: url, byteLimit: byteLimit)
            let report = try workspace.scanAll().adding(extraFindings)
            var record = EvidenceRecord(workspace: workspace, report: report)
            record.fetchedFrom = fetchedFrom
            record.fetchedRef = fetchedRef
            if let fetchedFrom { record.incident.downloadURL = fetchedFrom }
            var held: Quarantine.Item?
            if record.flaggedMalicious && (workspace.isArchive || holdFolders) {
                // Everything needed has already been extracted into GitStrip's private folder, so the
                // original can be moved out of reach before the person even sees the results.
                if let item = try? quarantine.hold(url, id: record.id, reason: Quarantine.reason(report)) {
                    held = item
                    record.quarantine = QuarantineInfo(status: .held, originalPath: url.path,
                                                       heldPath: quarantine.heldURL(item).path, movedAt: item.movedAt)
                }
            }
            if workspace.isArchive || record.flaggedMalicious { try? evidence.save(record) }
            evidence.purgeExpired()
            quarantine.purgeExpired(pinned: evidence.pinnedIDs())
            return ScanResult(workspace: workspace, report: report, record: record, held: held)
        }.value
    }

    private func show(_ result: ScanResult, originalURL: URL) {
        show(workspace: result.workspace, report: result.report, record: result.record, held: result.held, originalURL: originalURL)
    }

    private func show(workspace: Workspace, report: ScanReport, record: EvidenceRecord, held: Quarantine.Item?, originalURL: URL) {
        self.workspace = workspace
        self.report = report
        self.record = record
        self.held = held
        self.originalURL = originalURL
        // Everything strippable starts as "strip". Keeping something is an explicit choice.
        for finding in report.strippable { decisions[finding.id] = .strip }
        selectedID = report.findings.first?.id
        phase = .results
    }

    func showPending(_ detection: PendingDetection) {
        if case .working = phase { return }
        pending.removeAll { $0.id == detection.id }
        // A malicious download still on screen goes back in the queue rather than being dropped, so
        // switching between detections never loses one. (Its keep/strip choices start afresh.)
        if case .results = phase, let workspace, let report, let record, let originalURL, record.flaggedMalicious {
            pending.insert(PendingDetection(workspace: workspace, report: report, record: record, held: held,
                                            originalURL: originalURL), at: 0)
            self.workspace = nil   // keep its files: reset() would delete them
        }
        reset(showNext: false)
        origin = .watcher
        show(workspace: detection.workspace, report: detection.report, record: detection.record,
             held: detection.held, originalURL: detection.originalURL)
        bringToFront()
    }

    /// From a notification click: show that detection, as Review in the menu does. While a scan is
    /// running it stays in the queue and the window just comes forward.
    func showDetection(recordID: String) {
        if let p = pending.first(where: { $0.record.id == recordID }) {
            showPending(p)
            if case .working = phase { bringToFront() }
        } else {
            bringToFront()
        }
    }

    func bringToFront() {
        NSApp.setActivationPolicy(.regular)
        if NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) == nil { openMainWindow?() }
        NSApp.activate(ignoringOtherApps: true)
    }

    func reset() { reset(showNext: true) }

    private func reset(showNext: Bool) {
        workspace?.cleanUp()
        workspace = nil
        unreadableURL = nil
        linkNote = nil
        if let fetchedFolder { try? FileManager.default.removeItem(at: fetchedFolder); self.fetchedFolder = nil }
        report = nil
        decisions = [:]
        selectedID = nil
        done = nil
        record = nil
        held = nil
        originalURL = nil
        showHeldNotice = false
        heldNoticeWaiting = false
        showReportForm = false
        phase = .idle
        if showNext, let next = pending.first {
            pending.removeFirst()
            origin = .watcher
            show(workspace: next.workspace, report: next.report, record: next.record, held: next.held, originalURL: next.originalURL)
        }
    }

    func cleanUp() {
        workspace?.cleanUp()
        pending.forEach { $0.workspace.cleanUp() }
        if let fetchedFolder { try? FileManager.default.removeItem(at: fetchedFolder) }
    }

    // MARK: - Holding area

    /// Moves a folder (or an archive that was not moved automatically) to the holding area.
    func holdOriginal() {
        guard held == nil, let url = originalURL, var r = record, let report else { return }
        do {
            let item = try quarantine.hold(url, id: r.id, reason: Quarantine.reason(report))
            held = item
            r.quarantine = QuarantineInfo(status: .held, originalPath: url.path, heldPath: quarantine.heldURL(item).path, movedAt: item.movedAt)
            updateRecord(r)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func deleteHeldPermanently() {
        guard let item = held else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loc("Delete \(item.originalName) permanently?")
        alert.informativeText = loc("It will not go to the Bin. GitStrip's evidence record (hashes, file list and the suspicious code as text) is kept for \(Retention.label(Retention.days)), or until you delete it if you choose “Keep until I delete it”. If the police, a security researcher or your employer may want the original file itself, keep it in the holding area for now, or use “Export Sample for Investigators” first.")
        alert.addButton(withTitle: loc("Delete Permanently"))
        alert.addButton(withTitle: loc("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try quarantine.delete(item)
            held = nil
            setQuarantineStatus(.deleted)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func restoreHeld() {
        guard let item = held else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = loc("Move \(item.originalName) back to its original location?")
        alert.informativeText = loc("GitStrip found code in this file that would run on your Mac (\(item.reason)). Anyone who extracts it — or a browser or app that extracts it automatically — gets that code back. The cleaned copy GitStrip makes is the safe one to use.\n\nIt will go back to:\n\(item.originalPath)")
        alert.addButton(withTitle: loc("Leave It in the Holding Area"))
        let restore = alert.addButton(withTitle: loc("Move It Back — I Understand the Risk"))
        restore.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            let url = try quarantine.restore(item)
            watcher.noteMovedBack(url, reason: item.reason)
            held = nil
            originalURL = url
            setQuarantineStatus(.restored)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            let message = NSAlert(error: error)
            message.informativeText += "\n\n" + loc("Use “Restore To…” in the Evidence window to choose another folder.")
            message.runModal()
        }
    }

    func restore(_ item: Quarantine.Item, chooseLocation: Bool) {
        var destination: URL?
        if chooseLocation {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = item.originalName
            panel.title = loc("Restore to…")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
        } else {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = loc("Move \(item.originalName) back?")
            alert.informativeText = loc("GitStrip found code in it that would run on your Mac (\(item.reason)). It will go back to \(item.originalPath).")
            alert.addButton(withTitle: loc("Cancel"))
            alert.addButton(withTitle: loc("Move It Back")).hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            let url = try quarantine.restore(item, to: destination)
            watcher.noteMovedBack(url, reason: item.reason)
            updateStoredQuarantine(id: item.id, status: .restored)
            if held?.id == item.id { held = nil; originalURL = url }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func delete(_ item: Quarantine.Item) {
        let alert = NSAlert()
        alert.messageText = loc("Delete \(item.originalName) permanently?")
        alert.informativeText = loc("The evidence record stays until it expires.")
        alert.addButton(withTitle: loc("Delete Permanently"))
        alert.addButton(withTitle: loc("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try quarantine.delete(item)
            updateStoredQuarantine(id: item.id, status: .deleted)
            if held?.id == item.id { held = nil }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func setQuarantineStatus(_ status: QuarantineInfo.Status) {
        guard var r = record, r.quarantine != nil else { return }
        r.quarantine?.status = status
        r.quarantine?.changedAt = Date()
        updateRecord(r)
    }

    private func updateStoredQuarantine(id: String, status: QuarantineInfo.Status) {
        if record?.id == id { setQuarantineStatus(status); return }
        guard var r = evidence.load(id) else { return }
        r.quarantine?.status = status
        r.quarantine?.changedAt = Date()
        try? evidence.save(r)
    }

    // MARK: - Updates

    /// Checks the update feed: at most once a day automatically, or now when asked. Never installs anything.
    private func info(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: - Evidence

    /// Deletes expired records and held originals, keeping pinned ones.
    func purgeExpired() {
        evidence.purgeExpired()
        quarantine.purgeExpired(pinned: evidence.pinnedIDs())
    }

    func isPinned(_ id: String) -> Bool {
        (record?.id == id ? record : evidence.load(id))?.pinned ?? false
    }

    /// When a held original will be deleted: nil if its record is kept until the person deletes it.
    func deletionDate(_ item: Quarantine.Item) -> Date? {
        isPinned(item.id) ? nil : item.expiresAt
    }

    /// "Keep until I delete it" for a record and its held original.
    func setPinned(_ id: String, _ pinned: Bool) {
        guard var r = (record?.id == id ? record : evidence.load(id)) else { return }
        r.pinned = pinned
        r.expiryWarned = false
        if record?.id == id { updateRecord(r) } else { try? evidence.save(r) }
    }

    /// Warns, once per record, a few days before a record and its held original are deleted.
    func checkExpiries(now: Date = Date()) {
        for var r in evidence.all(now: now) where !r.expiryWarned {
            guard let expires = r.expiresAt, expires.timeIntervalSince(now) < Retention.warnBefore else { continue }
            Notifier.post(title: loc("Evidence for \(r.source.name) will be deleted soon"),
                          body: loc("On \(expires.formatted(date: .abbreviated, time: .omitted)). Save the PDF report now, or open Evidence and choose “Keep until I delete it”."),
                          id: r.id)
            r.expiryWarned = true
            if record?.id == r.id { updateRecord(r) } else { try? evidence.save(r) }
        }
    }

    func updateRecord(_ r: EvidenceRecord) {
        record = r
        try? evidence.save(r)
    }

    func setIncident(_ incident: IncidentDetails) {
        guard var r = record, r.incident != incident else { return }
        r.incident = incident
        updateRecord(r)
    }

    func exportPDF(_ record: EvidenceRecord) {
        let record = (self.record?.id == record.id ? self.record : nil) ?? evidence.load(record.id) ?? record
        let panel = NSSavePanel()
        panel.title = loc("Save evidence report")
        panel.message = loc("A PDF of everything GitStrip found and everything you told it. Code is printed as text and web addresses are defanged.")
        panel.nameFieldStringValue = loc("GitStrip report - \(ArchiveTool.splitName(URL(fileURLWithPath: record.source.name)).base).pdf")
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PDFReport.render(record, screenshots: evidence.screenshotLoader(for: record.id), region: reportingRegionID).write(to: url, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Saves the held original inside a zip encrypted with the password "infected", for investigators.
    func exportSample(_ item: Quarantine.Item) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = loc("Export a copy of the malicious file?")
        alert.informativeText = loc("GitStrip will save it inside a zip locked with the password “infected” — the standard way to send malware to the police, your employer's security team or researchers (such as MalwareBazaar). Nothing can extract or run it by accident while it stays zipped.\n\nOnly send it to people who asked for it, and never unzip it on a computer you use.")
        alert.addButton(withTitle: loc("Choose Where to Save…"))
        alert.addButton(withTitle: loc("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let panel = NSSavePanel()
        panel.title = loc("Save malware sample")
        panel.nameFieldStringValue = "\(ArchiveTool.splitName(URL(fileURLWithPath: item.originalName)).base)-sample-password-infected.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        watcher.expectWrite(url)
        let record = self.record?.id == item.id ? self.record : evidence.load(item.id)
        do {
            try SampleExport.write(held: quarantine.heldURL(item), originalName: item.originalName, record: record, to: url)
            watcher.noteWritten(url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            watcher.cancelWrite(url)
            NSAlert(error: error).runModal()
        }
    }

    /// Picks any project (a cleaned copy, usually) to open in a sandbox.
    func chooseSandboxProject() {
        let panel = NSOpenPanel()
        panel.title = loc("Choose a cleaned project to try in a sandbox")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { sandboxProject = url }
    }

    func exportJSON(_ record: EvidenceRecord) {
        let panel = NSSavePanel()
        panel.title = loc("Save evidence record")
        panel.message = loc("The full record as JSON text, for investigators.")
        panel.nameFieldStringValue = loc("GitStrip record - \(record.id).json")
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? EvidenceStore.encoder.encode(record) {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    // MARK: - Screenshots

    func addScreenshot(data: Data, caption: String = "") {
        guard var r = record else { return }
        do {
            let shot = try evidence.addScreenshot(data, caption: caption, to: r.id)
            r.incident.screenshots.append(shot)
            updateRecord(r)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func removeScreenshot(_ shot: IncidentDetails.Screenshot) {
        guard var r = record else { return }
        evidence.removeScreenshot(shot, from: r.id)
        r.incident.screenshots.removeAll { $0.id == shot.id }
        updateRecord(r)
    }

    func setCaption(_ caption: String, for shot: IncidentDetails.Screenshot) {
        guard var r = record, let i = r.incident.screenshots.firstIndex(where: { $0.id == shot.id }) else { return }
        r.incident.screenshots[i].caption = caption
        updateRecord(r)
    }

    /// Lets the person drag out a rectangle (or press Space and click a window) with the system screenshot tool.
    func captureScreenshot() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("gitstrip-shot-\(UUID().uuidString).png")
        let windows = NSApp.windows.filter(\.isVisible)
        windows.forEach { $0.orderOut(nil) }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            let ok = await Task.detached { () -> Bool in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-i", "-o", "-x", temp.path]
                guard (try? p.run()) != nil else { return false }
                p.waitUntilExit()
                return p.terminationStatus == 0
            }.value
            windows.forEach { $0.orderFront(nil) }
            NSApp.activate(ignoringOtherApps: true)
            if ok, let data = try? Data(contentsOf: temp) { addScreenshot(data: data) }
            try? FileManager.default.removeItem(at: temp)
        }
    }

    func chooseScreenshots() {
        let panel = NSOpenPanel()
        panel.title = loc("Add screenshots or photos")
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { if let data = try? Data(contentsOf: url) { addScreenshot(data: data) } }
    }

    func pasteScreenshot() {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) { addScreenshot(data: data) }
    }

    // MARK: - Decisions

    func decide(_ finding: Finding, _ decision: Decision) {
        guard finding.strippable else { return }
        if decision == .keep && decisions[finding.id] != .keep {
            guard confirmKeep(finding) else { return }
        }
        decisions[finding.id] = decision
    }

    func stripAll() {
        for finding in report?.strippable ?? [] { decisions[finding.id] = .strip }
    }

    private func confirmKeep(_ finding: Finding) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = loc("Keep \(finding.name)?")
        var text: String
        switch finding.kind {
        case .gitConfig where finding.action == .rebuildConfig:
            text = loc("If you keep it, this git config is left exactly as it is, including the settings GitStrip flagged. Git can run those settings as commands (\(finding.trigger.lowercased())).")
        case .unreadableArchive:
            text = loc("If you keep it, this archive stays in the cleaned copy. GitStrip could not look inside it, so it may contain hooks or anything else.")
        case .toolConfig:
            text = loc("If you keep it, this stays in the cleaned copy and your editor, AI assistant or package manager may run commands from it (\(finding.trigger.lowercased())). You do not need it to read or review the code.")
        case .suspiciousFile:
            text = loc("If you keep it, this file stays in the cleaned copy. GitStrip found signs that it hides code or a program. Opening or running it could start that code.")
        default:
            text = loc("If you keep it, this code stays in the cleaned copy and git will run it automatically on: \(finding.trigger).")
        }
        text += "\n\n" + loc("Anything that runs, runs as you, with access to everything you can access: your SSH keys, saved browser passwords, crypto wallets, cloud credentials and source code. It does not ask permission and usually shows nothing on screen.")
        if finding.risk >= .high {
            text += "\n\n" + loc("GitStrip rated this \(finding.risk.label.uppercased()). Only keep it if you know exactly what every line does.")
        }
        alert.informativeText = text
        alert.addButton(withTitle: loc("Strip it"))                          // default (Return)
        let keep = alert.addButton(withTitle: loc("Keep it — I understand the risk"))
        keep.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: - Stripping

    func stripAndSave() {
        guard let workspace, let report else { return }
        let chosen = toStrip
        let kept = toKeep

        if !kept.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = loc("\(kept.count) item(s) will be kept and can still run")
            alert.informativeText = kept.map { loc("• \($0.location) (\($0.risk.label))") }.joined(separator: "\n")
                + "\n\n" + loc("The cleaned copy will NOT be free of auto-run code. Are you sure?")
            alert.addButton(withTitle: loc("Go back"))
            alert.addButton(withTitle: loc("Continue and keep them"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }

        // A folder that was moved to the holding area is cleaned in GitStrip's copy and saved as a zip;
        // the held original stays untouched as evidence.
        let folderHeld = !workspace.isArchive && held != nil
        let output: URL
        let originalFolder = (originalURL ?? workspace.source).deletingLastPathComponent()
        if workspace.isArchive || folderHeld {
            let panel = NSSavePanel()
            panel.title = loc("Save the cleaned copy")
            panel.message = held == nil ? loc("The original is not changed.") : loc("The original is in GitStrip's holding area and is not changed.")
            panel.nameFieldStringValue = workspace.isArchive ? Workspace.defaultOutputName(for: workspace.source)
                                                             : (originalURL?.lastPathComponent ?? "project") + "-hooks-stripped.zip"
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            panel.directoryURL = fetchedFolder != nil ? downloads : (FileManager.default.fileExists(atPath: originalFolder.path) ? originalFolder : nil)
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            output = url
            watcher.expectWrite(url)
        } else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = loc("Strip \(chosen.count) item(s) from this folder?")
            alert.informativeText = loc("This changes \(workspace.source.lastPathComponent) in place and cannot be undone:\n\n• the chosen items are deleted permanently\n• every git config is rebuilt from GitStrip's safe list (unless you kept it)\n• all .sample hooks are deleted and every hooks folder is left empty\n• executable permission is removed from every file (use chmod +x on scripts you have read)\n• pipes, sockets and device files are deleted\n• archives inside the folder that changed are rewritten")
            alert.addButton(withTitle: loc("Cancel"))
            alert.addButton(withTitle: loc("Strip in place"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            output = workspace.source
        }

        phase = .working(loc("Stripping \(chosen.count) item(s)…"))
        let keptLocations = Set(kept.map { "\($0.location)|\($0.name)" })
        let keptList = kept.map(\.location)
        let heldFolder = folderHeld ? held.map { quarantine.heldURL($0) } : nil

        Task {
            do {
                let summary = try await Task.detached(priority: .userInitiated) { () throws -> DoneSummary in
                    let result: Workspace.StripResult
                    if let heldFolder {
                        // Pack a private copy of the held folder, clean it, and write a zip. Everything
                        // strippable is stripped here: the copy is re-scanned, so earlier choices cannot be matched.
                        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("GitStrip-copy-\(UUID().uuidString).tar")
                        defer { try? FileManager.default.removeItem(at: copy) }
                        try ArchiveTool.create(from: heldFolder, to: copy, formatSuffix: ".tar")
                        let ws = try Workspace(source: copy)
                        defer { ws.cleanUp() }
                        let fresh = try ws.scanAll()
                        result = try ws.strip(fresh.strippable, report: fresh)
                        try ws.writeCleanedArchive(to: output)
                    } else {
                        result = try workspace.strip(chosen, report: report)
                        try workspace.writeCleanedArchive(to: output)
                    }

                    // Verify by opening the result from scratch, exactly as a new file would be.
                    let check = try Workspace(source: output)
                    defer { check.cleanUp() }
                    let after = try check.scanAll()
                    let unexpected = after.strippable.filter { !keptLocations.contains("\($0.location)|\($0.name)") }
                    return DoneSummary(outputURL: output, isFolder: heldFolder == nil && !workspace.isArchive, removed: result.removed,
                                       kept: heldFolder == nil ? keptList : [], notes: result.notes,
                                       unexpectedRemaining: unexpected.map(\.location),
                                       keptStillPresent: after.strippable.count - unexpected.count)
                }.value
                done = summary
                if output != workspace.source { watcher.noteWritten(output) }
                if var r = record {
                    r.outcome = .init(cleanedCopy: output.path, removed: summary.removed, kept: summary.kept,
                                      verifiedClean: summary.unexpectedRemaining.isEmpty, completedAt: Date())
                    updateRecord(r)
                }
                phase = .done
            } catch {
                watcher.cancelWrite(output)
                phase = .failed(loc("Stripping failed: \(error.localizedDescription)\n\nNothing was saved. If this was a folder, some items may already have been removed — drop it again to re-check."))
            }
        }
    }
}
