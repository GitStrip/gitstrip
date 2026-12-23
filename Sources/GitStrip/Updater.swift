import AppKit
import GitStripCore
import Sparkle

/// Installs new versions with Sparkle. Scammers change tricks and new rules arrive in new releases,
/// so an out-of-date copy protects less.
///
/// The feed (appcast.xml) is attached to every GitHub release. Sparkle installs an update only if
/// it is signed with GitStrip's EdDSA key (whose public half is SUPublicEDKey in Info.plist) and
/// with the same Developer ID as this copy, so a tampered feed or download cannot install anything.
/// The only thing sent is the request for the feed: no system profile (SUEnableSystemProfiling is off).
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    private(set) var controller: SPUStandardUpdaterController!

    /// Sparkle needs a real app bundle with a feed and key; `swift run` builds have neither.
    var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    }

    func start() {
        guard isAvailable else { return }
        // Carry over the choice made with the old daily check (before Sparkle).
        let defaults = UserDefaults.standard
        if let old = defaults.object(forKey: "checkUpdates") as? Bool {
            controller.updater.automaticallyChecksForUpdates = old
            defaults.removeObject(forKey: "checkUpdates")
        }
        controller.startUpdater()
    }

    func checkForUpdates() {
        guard isAvailable else {
            let alert = NSAlert()
            alert.messageText = loc("Updates are not set up in this build")
            alert.informativeText = loc("Get the latest version from \(GitStripInfo.homepage).")
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }

    var automaticallyChecks: Bool {
        get { isAvailable && controller.updater.automaticallyChecksForUpdates }
        set { if isAvailable { controller.updater.automaticallyChecksForUpdates = newValue } }
    }

    var automaticallyInstalls: Bool {
        get { isAvailable && controller.updater.automaticallyDownloadsUpdates }
        set { if isAvailable { controller.updater.automaticallyDownloadsUpdates = newValue } }
    }

    // GitStrip often runs from the menu bar with no window: tell the person with a notification
    // instead of opening an update window over whatever they are doing.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate, !state.userInitiated else { return }
        let version = update.displayVersionString
        Task { @MainActor in
            Notifier.post(title: loc("GitStrip \(version) is available"),
                          body: loc("New versions check for new tricks. Choose GitStrip ▸ Check for Updates to install it."), id: "update")
        }
    }
}
