import AppKit
import GitStripCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - "We moved it" notice

/// Shown as soon as a scan decides a file is malicious.
struct HeldNoticeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "xmark.shield.fill").font(.system(size: 46)).foregroundStyle(.red).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(.title2.weight(.bold))
                    Text(verbatim: model.report.map(Quarantine.reason) ?? "")
                        .font(.callout.weight(.semibold)).foregroundStyle(.red)
                }
            }

            if let item = model.held {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("**GitStrip has moved it out of the way.** It is no longer at:")
                        Text(verbatim: item.originalPath).font(.callout.monospaced()).textSelection(.enabled)
                        if let date = model.deletionDate(item) {
                            Text("It is in GitStrip's holding area, under a name Finder will not open, and will be deleted automatically on \(date.formatted(date: .long, time: .omitted)).")
                        } else {
                            Text("It is in GitStrip's holding area, under a name Finder will not open, and is kept until you delete it.")
                        }
                        Text("**We recommend deleting it permanently.** GitStrip has already kept everything needed for a report — hashes, the file list and the code it found, as plain text. You can still save a cleaned copy to look at the project safely.")
                    }
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
            } else if model.workspace?.isArchive == false {
                GroupBox {
                    Text("This is a folder you opened yourself, so GitStrip has not moved it. Do not run git, npm or an editor in it. You can move it to the holding area now.")
                        .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Git never copies hooks when a repository is cloned, so code like this inside a download was put there on purpose. If someone sent you this as part of a job interview or a freelance task, it was very likely a scam. Reporting it helps stop the people behind it.")
                    Text("Tell GitStrip who sent it and how — while you still remember the details — and it will put everything into one PDF report for the police, the site where they contacted you, and your bank if money is involved.")
                    ReportingContactsView(compact: true)
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(6)
            } label: {
                Label("Report it", systemImage: "doc.text.magnifyingglass")
            }

            HStack {
                if model.held != nil {
                    Button("Delete Permanently") { model.deleteHeldPermanently() }
                    Button("Move Back…") { model.restoreHeld() }
                        .help("Put the original back where it was. Not recommended.")
                } else if model.workspace?.isArchive == false {
                    Button("Move to Holding Area") { model.holdOriginal() }
                }
                Spacer()
                Button("Review Findings") { dismiss() }
                Button("Add Details for a Report…") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.showReportForm = true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 640)
    }

    private var title: String {
        let name = model.held?.originalName ?? model.source?.lastPathComponent ?? String(localized: "This file")
        let headline = model.report.map(Quarantine.headline) ?? String(localized: "is malicious")
        return String(localized: "\(name) \(headline)",
                      comment: "Title: a file name, then “is malicious” or “contains live git hooks”")
    }
}

// MARK: - Report details

/// Everything the person knows about who sent the file. Saved as they type.
struct ReportFormView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var d = IncidentDetails()
    @State private var notes = ""
    @State private var loaded = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Details for your report").font(.title2.weight(.semibold))
                    Text("Fill in whatever you know — every field is optional. It is saved as you type, encrypted, kept with the evidence, and only ever stored on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { save(); dismiss() }
            }
            .padding(16)
            Divider()

            Form {
                Section("Who contacted you") {
                    TextField("Name", text: $d.contactName, prompt: Text("The name they used"))
                    TextField("Role", text: $d.claimedRole, prompt: Text("Recruiter, CTO, hiring manager…"))
                    TextField("Company", text: $d.claimedCompany, prompt: Text("The company they claimed"))
                    TextField("Website", text: $d.companyWebsite, prompt: Text("Company website they gave"))
                    TextField("Email", text: $d.emailAddresses, prompt: Text("Email address(es)"))
                    TextField("Phone", text: $d.phoneNumbers, prompt: Text("Phone number(s), WhatsApp…"))
                    TextField("Profiles", text: $d.profileLinks, prompt: Text("LinkedIn, GitHub, Telegram username…"), axis: .vertical)
                    TextField("Their story", text: $d.selfDescription, prompt: Text("How they described themselves, the company and the job"), axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("How the file reached you") {
                    Picker("First contact on", selection: $d.platform) {
                        Text(verbatim: "—").tag("")
                        ForEach(IncidentDetails.platforms, id: \.self) { Text(IncidentDetails.displayName($0)).tag($0) }
                    }
                    TextField("Job offered", text: $d.jobTitle, prompt: Text("Job or project they offered"))
                    Picker("Delivered by", selection: $d.deliveryMethod) {
                        Text(verbatim: "—").tag("")
                        ForEach(IncidentDetails.deliveryMethods, id: \.self) { Text(IncidentDetails.displayName($0)).tag($0) }
                    }
                    TextField("Link", text: $d.downloadURL, prompt: Text("Download or repository link, if there was one"))
                    OptionalDatePicker(title: "First contact", date: $d.firstContact)
                    OptionalDatePicker(title: "File received", date: $d.fileReceived)
                }
                Section("Calls") {
                    Toggle("There was a video or voice call", isOn: $d.hadVideoCall)
                    if d.hadVideoCall {
                        TextField("Platform", text: $d.callPlatform, prompt: Text("Zoom, Google Meet, Teams, Telegram…"))
                        TextField("Who was on it", text: $d.callParticipants, prompt: Text("Names, how they looked or sounded, camera on or off"), axis: .vertical)
                            .lineLimit(2...5)
                    }
                }
                Section {
                    Picker("Where you live", selection: Binding(
                        get: { d.country ?? model.reportingRegionID },
                        set: { d.country = $0; model.reportingRegionID = $0 })) {
                        ForEach(ReportingRegion.all) { Text($0.name).tag($0.id) }
                    }
                } header: {
                    Text("Your country")
                } footer: {
                    Text("So the report lists the right police and fraud services for you.")
                }
                Section {
                    screenshotStrip
                } header: {
                    Text("Screenshots")
                } footer: {
                    Text("Video call, chat messages, their profile, the job advert, emails. Images are re-saved as plain PNGs. Drag images here, paste, or capture part of the screen.")
                }
                Section("What happened") {
                    Toggle("I ran something from the file (git, npm, opened it in an editor…)", isOn: $d.ranAnything)
                    if d.ranAnything {
                        TextField("What ran", text: $d.whatRan, prompt: Text("What you ran, and when"), axis: .vertical).lineLimit(2...4)
                        Button("What to do now…") { model.showIncidentHelp = true }
                    }
                    TextField("Losses", text: $d.losses, prompt: Text("Money, crypto, accounts or data lost or accessed"), axis: .vertical).lineLimit(1...4)
                    TextField("Other notes", text: $d.otherNotes, prompt: Text("Anything else worth telling the police"), axis: .vertical).lineLimit(2...6)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Text("The PDF also includes the hashes, file list, findings and code GitStrip recorded.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let r = model.record {
                    Button("Save PDF Report…") { save(); model.exportPDF(r) }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
        }
        .frame(width: 720, height: 620)
        .onAppear {
            guard !loaded else { return }
            d = model.record?.incident ?? IncidentDetails()
            loaded = true
        }
        .onChange(of: d) { _, _ in save() }
        .onDisappear { save() }
    }

    private func save() {
        // Screenshots are managed by the model; keep its list.
        var copy = d
        copy.screenshots = model.record?.incident.screenshots ?? []
        model.setIncident(copy)
    }

    private var screenshotStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            let shots = model.record?.incident.screenshots ?? []
            if !shots.isEmpty, let id = model.record?.id {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(shots) { shot in
                            ScreenshotThumb(shot: shot, url: model.evidence.screenshotURL(shot, recordID: id))
                        }
                    }
                }
                .frame(height: 150)
            }
            HStack {
                Button { model.captureScreenshot() } label: { Label("Capture Screen Area…", systemImage: "camera.viewfinder") }
                    .help("Drag over part of the screen, or press Space and click a window")
                Button { model.chooseScreenshots() } label: { Label("Add Images…", systemImage: "photo.badge.plus") }
                Button { model.pasteScreenshot() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(dropTargeted ? Color.accentColor.opacity(0.12) : .clear))
        .dropDestination(for: URL.self) { urls, _ in
            for url in urls { if let data = try? Data(contentsOf: url) { model.addScreenshot(data: data) } }
            return true
        } isTargeted: { dropTargeted = $0 }
    }
}

struct ScreenshotThumb: View {
    @Environment(AppModel.self) private var model
    let shot: IncidentDetails.Screenshot
    let url: URL
    @State private var caption = ""

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                if let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 160, height: 100)
                        .background(Color.black.opacity(0.05))
                }
                Button { model.removeScreenshot(shot) } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel(Text("Remove screenshot"))
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(3)
            }
            TextField("Caption", text: $caption)
                .textFieldStyle(.roundedBorder).font(.caption).frame(width: 160)
                .onSubmit { model.setCaption(caption, for: shot) }
                .onChange(of: caption) { _, value in model.setCaption(value, for: shot) }
        }
        .onAppear { caption = shot.caption }
    }
}

struct OptionalDatePicker: View {
    let title: LocalizedStringKey
    @Binding var date: Date?

    var body: some View {
        HStack {
            Toggle(title, isOn: Binding(get: { date != nil }, set: { date = $0 ? (date ?? Date()) : nil }))
            if date != nil {
                DatePicker(String(), selection: Binding(get: { date ?? Date() }, set: { date = $0 }), displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
        }
    }
}

// MARK: - Holding area list

struct HoldingAreaList: View {
    @Environment(AppModel.self) private var model
    @State private var items: [Quarantine.Item] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Holding area").font(.headline)
            if items.isEmpty {
                Text("Nothing held. Files GitStrip judges malicious are moved here and deleted after \(Retention.label(model.retentionDays)), unless you keep their evidence record.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.isFolder ? "folder.fill.badge.minus" : "archivebox.fill").foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.originalName).font(.body.weight(.semibold))
                        Text(verbatim: heldSummary(item))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Menu("Restore") {
                        Button("Move Back to Original Location") { model.restore(item, chooseLocation: false); reload() }
                        Button("Restore To…") { model.restore(item, chooseLocation: true); reload() }
                    }
                    .fixedSize()
                    Button("Export Sample…") { model.exportSample(item) }
                        .help("Save a copy inside a zip with the password “infected”, the standard way to send malware to investigators and researchers")
                    Button("Delete", role: .destructive) { model.delete(item); reload() }
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() { items = model.quarantine.all(pinned: model.evidence.pinnedIDs()) }

    private func heldSummary(_ item: Quarantine.Item) -> String {
        let when = model.deletionDate(item).map { String(localized: "deleted \($0.formatted(date: .abbreviated, time: .omitted))") }
            ?? String(localized: "kept until you delete it")
        return String(localized: "From \(item.originalPath) · \(item.reason) · \(when)")
    }
}

// MARK: - Background settings

struct BackgroundSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var loginItem = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var watcher = model.watcher
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Check new archives in Downloads automatically", isOn: $watcher.isEnabled)
            if watcher.isEnabled && model.notificationsAllowed == false {
                HStack(alignment: .firstTextBaseline) {
                    Label("Notifications are off for GitStrip, so with its window closed you will not hear about a malicious download. It is still moved to the holding area.",
                          systemImage: "bell.slash")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Turn On…") { NSWorkspace.shared.open(Notifier.settingsURL) }
                        .controlSize(.small)
                }
            }
            Toggle("Also check the Desktop", isOn: $watcher.watchDesktop).disabled(!watcher.isEnabled)
            Toggle("Notify me when a file is fine, too", isOn: $watcher.notifyClean).disabled(!watcher.isEnabled)
            ProjectFoldersView(watcher: watcher)
            Toggle("Open GitStrip at login (keeps checking with the window closed)", isOn: $loginItem)
                .onChange(of: loginItem) { _, on in
                    do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription; loginItem = LoginItem.isEnabled }
                }
            if let loginError { Text(verbatim: loginError).font(.caption).foregroundStyle(.red) }
            Text("Malicious files are moved to the holding area and you get a notification. Safari unpacks zips by itself unless you turn off Safari ▸ Settings ▸ General ▸ “Open ‘safe’ files after downloading” — GitStrip checks folders it unpacks too, but turning that off is safer.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { model.refreshNotificationPermission() }
    }
}


/// Folders where code arrives without passing through Downloads (git clone in Terminal, say).
struct ProjectFoldersView: View {
    @Bindable var watcher: DownloadsWatcher

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Also check new projects in these folders").padding(.top, 4)
            ForEach(watcher.projectFolders, id: \.self) { folder in
                HStack {
                    Image(systemName: "folder")
                    Text(verbatim: (folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Remove") { watcher.projectFolders.removeAll { $0 == folder } }.controlSize(.small)
                }
            }
            HStack {
                Button("Add Folder…", action: choose).controlSize(.small)
                ForEach(watcher.suggestedProjectFolders.prefix(3), id: \.self) { folder in
                    Button {
                        watcher.projectFolders.append(folder)
                    } label: {
                        Text(verbatim: "+ " + (folder.path as NSString).abbreviatingWithTildeInPath)
                    }.controlSize(.small)
                }
            }
            Text("A repository cloned or unpacked into one of these folders (or one folder down) is checked as it arrives. GitStrip only warns you here; it never moves your own projects.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!watcher.isEnabled)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = loc("Watch")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !watcher.projectFolders.contains(url) { watcher.projectFolders.append(url) }
    }
}


// MARK: - Evidence settings

struct RetentionSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            Picker("Keep evidence and held files for", selection: $model.retentionDays) {
                ForEach(Retention.choices, id: \.self) { Text(Retention.label($0)).tag($0) }
                if !Retention.choices.contains(model.retentionDays) { Text(Retention.label(model.retentionDays)).tag(model.retentionDays) }
            }
            .frame(maxWidth: 420)
            Text("Police, banks and employers can take weeks to ask for evidence. GitStrip warns you \(Int(Retention.warnBefore / 86400)) days before anything is deleted. To keep one record for as long as you need, tick “Keep until I delete it” next to it in Evidence Reports (Help menu). Records are encrypted with a key kept in your keychain.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct UpdateSettingsView: View {
    @State private var checks = Updater.shared.automaticallyChecks
    @State private var installs = Updater.shared.automaticallyInstalls

    var body: some View {
        let updater = Updater.shared
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Check for new versions once a day", isOn: Binding(get: { checks }, set: { checks = $0; updater.automaticallyChecks = $0 }))
                .disabled(!updater.isAvailable)
            Toggle("Download and install new versions automatically", isOn: Binding(get: { installs }, set: { installs = $0; updater.automaticallyInstalls = $0 }))
                .disabled(!updater.isAvailable || !checks)
            (updater.isAvailable
                 ? Text("GitStrip downloads one small file from GitHub to see whether a newer version exists; nothing about you or your files is sent. An update is installed only if it carries GitStrip's own signature and Apple's notarisation.")
                 : Text("Updates are not set up in this build. Get new versions from \(GitStripInfo.homepage)."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Check Now") { updater.checkForUpdates() }.disabled(!updater.isAvailable)
        }
    }
}

// MARK: - Where to report

/// The reporting services for the chosen country, with a country picker.
struct ReportingContactsView: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        @Bindable var model = model
        let region = ReportingRegion.region(model.reportingRegionID)
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            Picker("Where you live", selection: $model.reportingRegionID) {
                ForEach(ReportingRegion.all) { Text($0.name).tag($0.id) }
            }
            .frame(maxWidth: 460)
            ForEach(region.contacts.filter { !compact || $0.url != nil || $0.phone != nil }, id: \.self) { c in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Text(c.name).fontWeight(.semibold)
                        if let url = c.url, let link = URL(string: url) {
                            Link(c.displayURL ?? url, destination: link)
                        }
                        if let phone = c.phone { Text(phone).textSelection(.enabled).foregroundStyle(.secondary) }
                    }
                    if !compact { Text(c.what).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if !compact {
                Divider()
                Text("Wherever you live").fontWeight(.semibold)
                ForEach(ReportingRegion.everywhere, id: \.self) { c in
                    Text("**\(c.name).** \(c.what)").fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Emergency: \(region.emergency). Details checked \(ReportingRegion.checked) — services change, so check the official site.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
