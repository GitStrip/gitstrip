import AppKit
import GitStripCore
import SwiftUI
import UserNotifications

@main
struct GitStripApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    init() { Theme.registerFonts() }

    var body: some Scene {
        Window("GitStrip", id: "main") {
            ContentView()
                .environment(model)
        }

        MenuBarExtra {
            MenuBarContent().environment(model)
        } label: {
            MenuBarLabel().environment(model)
        }

        Settings {
            TabView {
                Form { AppearanceSettingsView() }
                    .formStyle(.grouped)
                    .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
                Form { BackgroundSettingsView() }
                    .formStyle(.grouped)
                    .tabItem { Label("Automatic checks", systemImage: "eye") }
                Form { RetentionSettingsView() }
                    .formStyle(.grouped)
                    .tabItem { Label("Evidence", systemImage: "doc.text.magnifyingglass") }
                Form { UpdateSettingsView() }
                    .formStyle(.grouped)
                    .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            }
            .frame(width: 600, height: 560)
            .environment(model)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updater.shared.checkForUpdates() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Archive or Folder…") { model.chooseFile() }
                    .keyboardShortcut("o")
                Button("Start Over") { model.reset() }
                    .keyboardShortcut("n")
                Button("Check a Link…") { model.showLinkCheck = true }
                    .keyboardShortcut("l")
                Button("Try a Project in a Sandbox…") { model.chooseSandboxProject() }
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(AppModel.Page.allCases.enumerated()), id: \.element) { index, page in
                    Button(page.title) { model.page = page; model.openMainWindow?() }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("Welcome Guide") { model.showWelcome = true }
                Button("What GitStrip Checks") { model.showRules = true }
                Button("Evidence Reports…") { model.showEvidence = true }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("I Already Ran Code From a Suspicious Project…") { model.showIncidentHelp = true }
                Button("Check This Mac for Signs of Malware…") { model.showMacCheck = true }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Finder ▸ right-click ▸ Quick Actions (or Services) ▸ Check with GitStrip.
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        MainActor.assumeIsolated {
            let model = AppModel.shared
            model.purgeExpired()
            model.checkExpiries()
            Updater.shared.start()
            // Purges and expiry warnings also run while GitStrip stays open in the menu bar.
            Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { _ in
                MainActor.assumeIsolated {
                    AppModel.shared.purgeExpired()
                    AppModel.shared.checkExpiries()
                }
            }
            // For testing: GITSTRIP_OPEN opens a file or folder at launch, as if it had been dropped.
            // GITSTRIP_APPEARANCE (system, light or dark) overrides the setting for this launch only.
            (ProcessInfo.processInfo.environment["GITSTRIP_APPEARANCE"].flatMap(Theme.Appearance.init(rawValue:)) ?? Theme.Appearance.current).apply()
            if let page = ProcessInfo.processInfo.environment["GITSTRIP_PAGE"].flatMap(AppModel.Page.init(rawValue:)) {
                model.page = page
            }
            if let path = ProcessInfo.processInfo.environment["GITSTRIP_OPEN"], !path.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.open(URL(fileURLWithPath: path)) }
            }
            model.watcher.onItem = { url, inProjects in model.scanInBackground(url, inProjectFolder: inProjects) }
            model.watcher.restart()
            if Notifier.available {
                UNUserNotificationCenter.current().delegate = self
                Notifier.requestPermission()
                // Recheck the permission when GitStrip comes forward or any of its menus opens (the
                // menu bar menu opens without activating the app), so a change in System Settings shows.
                for name in [NSApplication.didBecomeActiveNotification, NSMenu.didBeginTrackingNotification] {
                    NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                        MainActor.assumeIsolated { model.refreshNotificationPermission(); model.watcher.recheckIfRefused() }
                    }
                }
                model.refreshNotificationPermission()
            }
        }
        // With the window closed and the watcher on, GitStrip carries on from the menu bar only.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow, window.canBecomeMain else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let othersOpen = NSApp.windows.contains { $0 !== window && $0.isVisible && $0.canBecomeMain }
                    if !othersOpen && AppModel.shared.watcher.isEnabled { NSApp.setActivationPolicy(.accessory) }
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["record"] as? String ?? ""
        Task { @MainActor in AppModel.shared.showDetection(recordID: id) }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    /// The Finder service: checks the chosen folder or file, exactly as if it had been dropped on the window.
    @objc func checkWithGitStrip(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let url = (pasteboard.readObjects(forClasses: [NSURL.self],
                                                options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first else {
            error.pointee = loc("Choose a folder or a file to check.") as NSString
            return
        }
        Task { @MainActor in
            AppModel.shared.bringToFront()
            AppModel.shared.open(url)
        }
    }

    /// Files dropped on the Dock icon, opened with "Open With → GitStrip", or sent by the editor
    /// extensions (`open -a GitStrip <folder>`). When the window was closed and GitStrip was running
    /// from the menu bar only, the window has to come back first, or the check runs with nothing on screen.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            AppModel.shared.bringToFront()
            AppModel.shared.open(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !AppModel.shared.watcher.isEnabled }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { AppModel.shared.bringToFront() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.cleanUp() }
    }
}

/// The menu bar icon. Its view is always alive, so it also hands the model a way to reopen the window.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: !model.pending.isEmpty ? "exclamationmark.shield.fill"
              : (model.backgroundChecking != nil || !model.watcher.arriving.isEmpty) ? "hourglass"
              : (model.watcher.isRunning ? "scissors" : "scissors.badge.ellipsis"))
            .accessibilityLabel(!model.pending.isEmpty ? loc("GitStrip: \(model.pending.count) malicious download(s) to review")
                                : model.backgroundChecking.map { loc("GitStrip: checking \($0.lastPathComponent)") } ?? "GitStrip")
            .onAppear { model.openMainWindow = { openWindow(id: "main") } }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.watcher.isRunning {
            let others = model.watcher.otherFolderNames
            Text(others.isEmpty ? loc("Checking new files in Downloads")
                                : loc("Checking new files in Downloads, \(others.joined(separator: ", "))"))
        } else {
            Text("Automatic checks are off")
        }
        if let checking = model.backgroundChecking {
            Text("Checking \(checking.lastPathComponent)…")
            if !model.backgroundQueue.isEmpty { Text("\(model.backgroundQueue.count) more waiting") }
        }
        ForEach(model.watcher.arriving, id: \.url) { a in
            Text(a.inProjectFolder ? "Waiting for \(a.url.lastPathComponent) to finish copying"
                                   : "Waiting for \(a.url.lastPathComponent) to finish downloading")
        }
        if model.watcher.isRunning && !model.watcher.unreadable.isEmpty {
            Button("GitStrip Cannot See Downloads — Allow…") { NSWorkspace.shared.open(DownloadsWatcher.filesAndFoldersSettings) }
        }
        if model.watcher.isRunning && model.notificationsAllowed == false {
            Button("Notifications Are Off — Turn On…") { NSWorkspace.shared.open(Notifier.settingsURL) }
        }
        if !model.pending.isEmpty {
            Divider()
            ForEach(model.pending) { p in
                Button("Review \(p.originalURL.lastPathComponent) (malicious)") { model.showPending(p) }
            }
        }
        if !model.recentChecks.isEmpty {
            Divider()
            Text("Recently checked")
            ForEach(model.recentChecks) { c in
                Text(verbatim: "\(c.malicious ? "⛔︎" : "✓") \(c.name)")
            }
        }
        Divider()
        Button("Open GitStrip") { model.bringToFront() }
        Button("Check a File…") { model.bringToFront(); model.chooseFile() }
        Button("Evidence and Holding Area…") { model.bringToFront(); model.showEvidence = true }
        Toggle("Check Downloads Automatically", isOn: Binding(get: { model.watcher.isEnabled }, set: { model.watcher.isEnabled = $0 }))
        Divider()
        Button("Quit GitStrip") { NSApp.terminate(nil) }
    }
}

/// Light, dark, or the same as the Mac.
struct AppearanceSettingsView: View {
    @State private var appearance = Theme.Appearance.current

    var body: some View {
        Picker("Appearance", selection: Binding(get: { appearance }, set: { appearance = $0; Theme.Appearance.current = $0 })) {
            Text("System").tag(Theme.Appearance.system)
            Text("Light").tag(Theme.Appearance.light)
            Text("Dark").tag(Theme.Appearance.dark)
        }
        .pickerStyle(.segmented)
        Text("System follows your Mac's setting in System Settings → Appearance.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
