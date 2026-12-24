import AppKit
import GitStripCore
import SwiftUI

// MARK: - Window

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            Group {
                switch model.page {
                case .check: CheckPage()
                case .holding: HoldingPage()
                case .evidence: EvidenceView()
                case .incident: IncidentHelpView()
                case .macCheck: MacCheckView()
                case .rules: RulesView()
                }
            }
            // An explicit minimum stops wrapped text in a page from reporting a huge minimum height
            // (measured at zero width), which made the window content taller than the window.
            .frame(minWidth: 600, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background(Theme.paper)
            // The sidebar carries the name; the title bar says which page this is.
            .navigationTitle(model.page.title)
        }
        .frame(minWidth: 900, minHeight: 600)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            if case .working = model.phase { return false }
            model.open(url)
            return true
        } isTargeted: { model.isDropTargeted = $0 }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.page == .check && model.phase != .idle {
                    Button { model.reset() } label: { Label("Start Over", systemImage: "arrow.counterclockwise") }
                        .help("Start Over")
                }
                Button { model.chooseFile() } label: { Label("Open…", systemImage: "folder") }
                    .help("Open Archive or Folder…")
            }
        }
        .sheet(isPresented: $model.showHeldNotice) { HeldNoticeView().environment(model) }
        .sheet(isPresented: $model.showReportForm) { ReportFormView().environment(model) }
        .sheet(item: $model.sandboxProject) { SandboxView(project: $0).environment(model) }
        .sheet(isPresented: $model.showLinkCheck) { LinkCheckView().environment(model) }
        .sheet(isPresented: $model.showWelcome) { WelcomeView().environment(model) }
        .onChange(of: model.anyOtherSheetOpen) { _, _ in model.otherSheetsChanged() }
        .onChange(of: model.pending.count) { _, count in
            NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var heldCount = 0

    var body: some View {
        @Bindable var model = model
        List(selection: Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })) {
            // Plain headings, not Sections: a sidebar Section can always be collapsed, and with six
            // pages there is nothing worth hiding.
            row(.check, "Check", "checkmark.shield.fill", Theme.tileCheck)
            row(.holding, "Holding Area", "archivebox.fill", Theme.tileHolding, count: heldCount)
            row(.evidence, "Evidence", "doc.text.magnifyingglass", Theme.tileEvidence)
            heading("If you already ran it")
            row(.incident, "Already ran it?", "cross.case.fill", Theme.tileIncident)
            row(.macCheck, "Check This Mac", "stethoscope", Theme.tileMacCheck)
            heading("Learn")
            row(.rules, "What GitStrip checks", "list.bullet.rectangle.fill", Theme.tileLearn)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { SidebarBrand() }
        .safeAreaInset(edge: .bottom) { WatchStatus().padding(10) }
        .task(id: "\(model.phase)-\(model.page)-\(model.held?.id ?? "")") {
            heldCount = model.quarantine.all(pinned: model.evidence.pinnedIDs()).count
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            .selectionDisabled()
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ page: AppModel.Page, _ title: LocalizedStringKey, _ symbol: String, _ tint: Color, count: Int = 0) -> some View {
        HStack(spacing: 10) {
            SidebarTile(symbol: symbol, tint: tint)
            Text(title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                // Held files are dangerous ones, so their count is in the colour used for things that run.
                Text(verbatim: String(count))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.tileHolding))
                    .foregroundStyle(.white)
                    .accessibilityLabel(Text("\(count) held"))
            }
        }
        .padding(.vertical, 3)
        .tag(page)
    }
}

/// A sidebar icon: a white symbol on a small coloured tile, as in System Settings.
struct SidebarTile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.gradient)
                    .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
            )
            .accessibilityHidden(true)
    }
}

/// The top of the sidebar: GitStrip's icon and name.
struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "GitStrip").font(Theme.display(19)).foregroundStyle(Theme.ink)
                Text("Checks code before it runs").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 10)
        .accessibilityElement(children: .combine)
    }
}

/// The foot of the sidebar: whether GitStrip is watching for downloads, and where.
struct WatchStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let watcher = model.watcher
        let on = watcher.isRunning
        let blocked = !watcher.unreadable.isEmpty
        if let checking = model.backgroundChecking {
            BackgroundCheckStatus(url: checking, waiting: model.backgroundQueue.count + watcher.arriving.count)
        } else if let next = watcher.arriving.first {
            ArrivingStatus(arrival: next, others: watcher.arriving.count - 1 + model.backgroundQueue.count)
        } else {
            idle(on: on, blocked: blocked)
        }
    }

    private func idle(on: Bool, blocked: Bool) -> some View {
        let watcher = model.watcher
        return HStack(alignment: .top, spacing: 9) {
            PulsingDot(colour: blocked ? Theme.hook : (on ? Theme.safe : .secondary), pulsing: on && !blocked)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? (blocked ? "Cannot see Downloads" : "Watching Downloads") : "Automatic checks are off")
                    .font(.callout.weight(.semibold))
                if on && !watcher.otherFolderNames.isEmpty {
                    Text(verbatim: watcher.otherFolderNames.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                if blocked {
                    Button("Allow…") { NSWorkspace.shared.open(DownloadsWatcher.filesAndFoldersSettings) }
                        .buttonStyle(.link).font(.caption)
                } else {
                    SettingsLink { Text("Settings…") }.buttonStyle(.link).font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

/// Shown in place of the watching status while a new download is being checked by itself.
struct BackgroundCheckStatus: View {
    let url: URL
    let waiting: Int

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            ProgressView().controlSize(.small).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Checking \(url.lastPathComponent)…")
                    .font(.callout.weight(.semibold))
                    .lineLimit(2).truncationMode(.middle)
                Text("New in \(url.deletingLastPathComponent().lastPathComponent)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if waiting > 0 {
                    Text("\(waiting) more waiting")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.tileCheck.opacity(0.14)))
        .help(url.path.tildePath)
        .accessibilityElement(children: .combine)
    }
}

/// Shown while something new is still downloading or being copied, before GitStrip can check it.
struct ArrivingStatus: View {
    let arrival: DownloadsWatcher.Arrival
    let others: Int

    var body: some View {
        let name = arrival.url.lastPathComponent
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Theme.tileCheck)
                .symbolEffect(.pulse)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(arrival.inProjectFolder ? "Waiting for \(name) to finish copying" : "Waiting for \(name) to finish downloading")
                    .font(.callout.weight(.semibold))
                    .lineLimit(3).truncationMode(.middle)
                Text("GitStrip checks it as soon as it is complete.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if others > 0 {
                    Text("\(others) more waiting")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.tileCheck.opacity(0.10)))
        .help(arrival.url.path.tildePath)
        .accessibilityElement(children: .combine)
    }
}

struct PulsingDot: View {
    let colour: Color
    let pulsing: Bool
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                Circle().fill(colour.opacity(0.35))
                    .frame(width: 16, height: 16)
                    .scaleEffect(expanded ? 1 : 0.4)
                    .opacity(expanded ? 0 : 1)
                    .animation(.easeOut(duration: 1.8).repeatForever(autoreverses: false), value: expanded)
            }
            Circle().fill(colour).frame(width: 8, height: 8)
        }
        .frame(width: 16, height: 16)
        .onAppear { expanded = true }
        .accessibilityHidden(true)
    }
}

// MARK: - Check page

struct CheckPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .idle: CheckHome()
        case .working(let message): ScanningView(message: message)
        case .results: ResultsView()
        case .done: DoneView()
        case .failed(let message): FailedView(message: message)
        }
    }
}

struct CheckHome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Check before you open").font(Theme.display(36)).foregroundStyle(Theme.ink)
                    Text("Fake recruiters send \"take-home tasks\" that run malware the moment you use git, open the folder in your editor or run npm. GitStrip reads it without running anything, shows you any code that would run by itself, and makes a clean copy.")
                        .font(.title3).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 660, alignment: .leading)
                }
                DropPanel()
                if !model.recentChecks.isEmpty { RecentChecks() }
                HowItWorks()
            }
            .padding(.horizontal, 40).padding(.vertical, 34)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The drop target: three cards (an archive, a folder, a link) that spread apart when something is
/// dragged over the window, and a link field for checking a repository without downloading it yourself.
struct DropPanel: View {
    @Environment(AppModel.self) private var model
    @State private var link = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let targeted = model.isDropTargeted
        VStack(spacing: 22) {
            HStack(spacing: targeted ? 26 : -18) {
                tile("doc.zipper", angle: -9, lift: 6)
                tile("folder.fill", angle: 0, lift: 0).zIndex(1)
                tile("link", angle: 9, lift: 6)
            }
            .scaleEffect(targeted ? 1.08 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.7), value: targeted)
            .padding(.top, 8)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(targeted ? "Drop to check it" : "Drop an archive or project folder here")
                    .font(Theme.display(24)).foregroundStyle(Theme.ink)
                Text("zip · tar · tar.gz · tgz · tar.bz2 · tar.xz · 7z · rar — archives inside archives are opened too")
                    .font(.callout).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button { model.chooseFile() } label: { Text("Choose…").frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent).tint(Theme.ink).controlSize(.large)
                Text("or").foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    TextField("Paste a GitHub, GitLab or Bitbucket link", text: $link)
                        .textFieldStyle(.plain)
                        .onSubmit(checkLink)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
                .frame(maxWidth: 380)
                Button("Check a Link…") {
                    if link.trimmingCharacters(in: .whitespaces).isEmpty { model.showLinkCheck = true } else { checkLink() }
                }
                .controlSize(.large)
                .help("Check a GitHub, GitLab or Bitbucket link, or a download link, without cloning it")
            }
        }
        .padding(.vertical, 34).padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(targeted ? Theme.hook.opacity(0.07) : Theme.card))
        .overlay(MarchingBorder(active: targeted))
    }

    private func tile(_ symbol: String, angle: Double, lift: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Theme.card)
            .frame(width: 74, height: 90)
            .overlay(Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.ink))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.rule, lineWidth: 1.5))
            .shadow(color: Theme.ink.opacity(0.10), radius: 8, y: 4)
            .rotationEffect(.degrees(model.isDropTargeted ? angle / 2 : angle))
            .offset(y: lift)
    }

    private func checkLink() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.openLink(text, ref: nil)
        link = ""
    }
}

/// A dashed border whose dashes march while something is dragged over the window.
struct MarchingBorder: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !active || reduceMotion)) { context in
            let phase = active ? CGFloat(context.date.timeIntervalSinceReferenceDate * 30).truncatingRemainder(dividingBy: 20) : 0
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(active ? Theme.hook : Theme.rule,
                              style: StrokeStyle(lineWidth: active ? 2.5 : 1.5, dash: [10, 10], dashPhase: -phase))
        }
    }
}

struct RecentChecks: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Checked automatically").font(.headline).foregroundStyle(Theme.ink)
            VStack(spacing: 0) {
                ForEach(Array(model.recentChecks.prefix(5).enumerated()), id: \.element.id) { index, check in
                    if index > 0 { Divider() }
                    HStack(spacing: 10) {
                        Image(systemName: check.malicious ? "xmark.octagon.fill" : "checkmark.circle.fill")
                            .foregroundStyle(check.malicious ? Theme.signal : Theme.safe)
                        Text(verbatim: check.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(check.date, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 9).padding(.horizontal, 14)
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.rule))
        }
    }
}

/// Three steps, in order: what happens to something you drop on GitStrip.
struct HowItWorks: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            step(1, "Drop it on GitStrip", "Archive, folder or link, before you extract or open it.")
            step(2, "Read what it found", "Hooks, scripts and settings that would run are shown as plain text, with risky lines marked.")
            step(3, "Save a clean copy", "Everything that runs by itself is removed and the copy is checked again from scratch.")
        }
    }

    private func step(_ number: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "\(number)")
                .font(Theme.display(15)).foregroundStyle(Theme.hook)
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(Theme.hook, lineWidth: 1.5))
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 16)
    }
}

// MARK: - Scanning

/// While a check runs: the files streaming past as they are read, and anything that would run by
/// itself catching as it is found.
struct ScanningView: View {
    let message: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 0.5 : 0.08)) { _ in
            let snap = ScanProgress.snapshot()
            VStack(spacing: 26) {
                VStack(spacing: 8) {
                    Text(verbatim: message).font(Theme.display(22)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                    Label("Nothing from the archive is run — files are only read.", systemImage: "eye")
                        .font(.callout).foregroundStyle(.secondary)
                }

                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(snap.recent.enumerated()), id: \.offset) { index, path in
                            let caught = snap.caught.contains(path)
                            HStack(spacing: 8) {
                                Image(systemName: caught ? "exclamationmark.triangle.fill" : "doc.text")
                                    .foregroundStyle(caught ? Theme.hook : Theme.codeGutter)
                                    .frame(width: 14)
                                Text(verbatim: path).lineLimit(1).truncationMode(.head)
                                    .foregroundStyle(caught ? Theme.hook : Theme.codeText)
                            }
                            .opacity(0.25 + 0.75 * Double(index + 1) / Double(max(snap.recent.count, 1)))
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .padding(14)
                    .frame(width: 420, height: 270, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.codeBackground))
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: snap.filesRead.formatted())
                                .font(Theme.display(44)).monospacedDigit().foregroundStyle(Theme.ink)
                                .contentTransition(.numericText())
                            Text("files read").font(.callout).foregroundStyle(.secondary)
                        }
                        if !snap.caught.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Would run by itself").font(.caption.weight(.semibold)).foregroundStyle(Theme.hook)
                                ForEach(snap.caught.suffix(6), id: \.self) { path in
                                    Text(verbatim: (path as NSString).lastPathComponent)
                                        .font(.caption.monospaced()).lineLimit(1)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Capsule().fill(Theme.hook.opacity(0.14)))
                                        .foregroundStyle(Theme.hook)
                                }
                            }
                        }
                    }
                    .frame(width: 210, alignment: .leading)
                }
                ProgressView().controlSize(.small)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Done

struct DoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let done = model.done {
            let clean = done.unexpectedRemaining.isEmpty && done.kept.isEmpty
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VerdictBand(colour: clean ? Theme.safe : Theme.hook,
                                symbol: clean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                                title: clean ? String(localized: "Clean copy ready — nothing left that runs on its own")
                                             : String(localized: "Done, but not everything was removed"),
                                subtitle: done.outputURL.path) {
                        HStack {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([done.outputURL]) }
                            Button("Check Another") { model.reset() }.keyboardShortcut(.defaultAction)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Verification", systemImage: "checkmark.shield").font(.headline).foregroundStyle(Theme.ink)
                        if done.unexpectedRemaining.isEmpty {
                            Text(done.isFolder
                                 ? String(localized: "GitStrip reopened the folder from scratch, including every nested archive, and found nothing left to strip other than what you chose to keep.")
                                 : String(localized: "GitStrip reopened the saved archive from scratch, including every nested archive, and found nothing left to strip other than what you chose to keep."))
                                .foregroundStyle(Theme.safe)
                        } else {
                            Label("These were still found when the result was reopened. Do not use it — drop it on GitStrip again:",
                                  systemImage: "xmark.octagon.fill").foregroundStyle(Theme.signal)
                            ForEach(done.unexpectedRemaining, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                        }
                        if !done.kept.isEmpty {
                            Label("You chose to keep \(done.kept.count) item(s). They can still run:", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.hook)
                            ForEach(done.kept, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                        }
                    }
                    .card()

                    if !done.removed.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Removed (\(done.removed.count))").font(.headline).foregroundStyle(Theme.ink)
                            ForEach(done.removed, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                            ForEach(done.notes, id: \.self) { Text(verbatim: $0).font(.callout).foregroundStyle(.secondary) }
                        }
                        .card()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Before you run it", systemImage: "shippingbox").font(.headline).foregroundStyle(Theme.ink)
                        Text("**Cleaned does not mean safe to run.** Nothing in the copy runs by itself any more, but the project's own code — and the packages `npm install` downloads — run as soon as you start it, and that is where interview malware usually hides. Read the code here or in a plain text editor, and run it only inside a sandbox: a Linux container that cannot see your files, keys, passwords or wallets.")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                        Button("Try It in a Sandbox…") { model.sandboxProject = done.outputURL }
                    }
                    .card()

                    if let record = model.record {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Evidence for a report", systemImage: "doc.text.magnifyingglass").font(.headline).foregroundStyle(Theme.ink)
                            (record.expiresAt.map { Text("GitStrip saved a record of this archive (hashes, file list and the suspicious code as plain text) until \($0.formatted(date: .abbreviated, time: .omitted)). Add who sent it and how, then save a PDF to report it to the police, the job site and your bank.") }
                             ?? Text("GitStrip saved a record of this archive (hashes, file list and the suspicious code as plain text) until you delete it. Add who sent it and how, then save a PDF to report it to the police, the job site and your bank."))
                                .font(.callout)
                            if model.held != nil {
                                Text("The original is still in the holding area. We recommend deleting it permanently.")
                                    .font(.callout.weight(.semibold))
                            }
                            DisclosureGroup("Get it taken down") { TakedownLinksView(record: record).padding(.top, 4) }
                            HStack {
                                Button(record.incident.isEmpty ? String(localized: "Add Report Details…") : String(localized: "Edit Report Details…")) { model.showReportForm = true }
                                if model.held != nil {
                                    Button("Delete Original Permanently") { model.deleteHeldPermanently() }
                                }
                                Button("Save PDF Report…") { model.exportPDF(record) }
                            }
                        }
                        .card()
                    }

                    ResidualRisksBox()
                }
                .padding(32)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Verdict band

/// The coloured band at the top of results: the verdict in one line, what it means, and its actions.
struct VerdictBand<Actions: View>: View {
    let colour: Color
    let symbol: String
    let title: String
    var subtitle: String?
    @ViewBuilder var actions: Actions
    @Environment(\.colorScheme) private var colourScheme

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title).font(Theme.display(24)).foregroundStyle(.white)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(verbatim: subtitle).font(.callout).foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            actions.controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(colour.gradient)
                // Dark mode's colours are brighter, so the band is shaded to keep its white text readable.
                if colourScheme == .dark { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.38)) }
            }
        )
    }
}

// MARK: - Failed

struct FailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VerdictBand(colour: Theme.signal, symbol: "xmark.octagon.fill",
                            title: String(localized: "Could not check this"), subtitle: message) {
                    Button("Try Another") { model.reset() }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("If an archive cannot be checked, treat it as unsafe: do not extract it and run git inside it.")
                    if model.unreadableURL != nil {
                        Text("Archives built to break scanners often still open in Archive Utility or unzip. Do not extract it another way.")
                            .foregroundStyle(Theme.signal)
                        Button("Move to Holding Area") { model.holdUnreadable() }.controlSize(.large)
                    }
                }
                .card()
            }
            .padding(32)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Holding area page

struct HoldingPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Holding Area",
                           subtitle: "Files GitStrip judges malicious are moved here and deleted after \(Retention.label(model.retentionDays)), unless you keep their evidence record.",
                           symbol: "archivebox.fill", tint: Theme.signal)
                HoldingAreaList().card()
                if !model.watcher.movedBack.isEmpty {
                    MovedBackList().card()
                }
            }
            .padding(32)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { model.watcher.pruneMovedBack() }
    }
}

/// Malicious files the person moved back from the holding area, which GitStrip no longer warns about
/// while they are unchanged, each with a way to undo that.
struct MovedBackList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Moved back by you").font(.headline)
            Text("GitStrip does not warn about these again while they stay exactly as they are. If one changes, or a new file arrives with its name, it is checked like any other.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.watcher.movedBack) { item in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(Theme.hook)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.name).font(.body.weight(.semibold))
                        Text(verbatim: String(localized: "In \(URL(fileURLWithPath: item.path).deletingLastPathComponent().path.tildePath) · \(item.reason) · moved back \(item.date.formatted(date: .abbreviated, time: .shortened))"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                    Button("Check Again") { model.checkAgain(item) }
                        .help("Stop treating it as allowed, and check it now as if it had just arrived")
                }
            }
        }
    }
}
