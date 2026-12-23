import AppKit
import GitStripCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .idle:
                DropZoneView()
            case .working(let message):
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large)
                    Text(verbatim: message).font(.title3)
                    Text("Nothing from the archive is run — files are only read.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .results:
                ResultsView()
            case .done:
                DoneView()
            case .failed(let message):
                FailedView(message: message)
            }
        }
        .frame(minWidth: 980, minHeight: 680)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            if case .working = model.phase { return false }
            model.open(url)
            return true
        } isTargeted: { model.isDropTargeted = $0 }
        .toolbar {
            ToolbarItemGroup {
                if model.phase != .idle {
                    Button { model.reset() } label: { Label("Start Over", systemImage: "arrow.counterclockwise") }
                }
                Button { model.chooseFile() } label: { Label("Open…", systemImage: "folder") }
                Button { model.showRules = true } label: { Label("What GitStrip checks", systemImage: "list.bullet.rectangle") }
                    .help("Every loophole GitStrip knows about and how it handles each one")
                Button { model.showEvidence = true } label: { Label("Evidence", systemImage: "doc.text.magnifyingglass") }
                    .help("Records of checked archives, with PDF reports")
                Button { model.showIncidentHelp = true } label: {
                    Label("Already ran it?", systemImage: "cross.case")
                }
                .help("What to do if you already ran git or npm in a suspicious project")
            }
        }
        .sheet(isPresented: $model.showIncidentHelp) { IncidentHelpView().environment(model) }
        .sheet(isPresented: $model.showRules) { RulesView() }
        .sheet(isPresented: $model.showEvidence) { EvidenceView().environment(model) }
        .sheet(isPresented: $model.showHeldNotice) { HeldNoticeView().environment(model) }
        .sheet(isPresented: $model.showReportForm) { ReportFormView().environment(model) }
        .sheet(item: $model.sandboxProject) { SandboxView(project: $0).environment(model) }
        .sheet(isPresented: $model.showLinkCheck) { LinkCheckView().environment(model) }
        .sheet(isPresented: $model.showMacCheck) { MacCheckView().environment(model) }
        .sheet(isPresented: $model.showWelcome) { WelcomeView().environment(model) }
        .onChange(of: model.anyOtherSheetOpen) { _, _ in model.otherSheetsChanged() }
    }
}

// MARK: - Drop zone

struct DropZoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(model.isDropTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05))
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(model.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 3, dash: [12, 8]))
                VStack(spacing: 14) {
                    Image(systemName: model.isDropTargeted ? "tray.and.arrow.down.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 64, weight: .light))
                        .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
                    Text("Drop an archive or project folder here")
                        .font(.title.weight(.semibold))
                    Text("zip · tar · tar.gz · tgz · tar.bz2 · tar.xz · 7z · rar — archives inside archives are opened too")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Choose…") { model.chooseFile() }
                        Button("Check a Link…") { model.showLinkCheck = true }
                            .help("Check a GitHub, GitLab or Bitbucket link, or a download link, without cloning it")
                    }
                    .controlSize(.large)
                    .padding(.top, 6)
                }
                .padding(40)
            }
            .frame(maxWidth: 720, maxHeight: 340)

            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text("**Why this matters.** Git runs hooks — small scripts inside `.git/hooks` — automatically when you commit, check out a branch, merge or push. A hook runs as *you*, with no prompt and usually no visible output. Fake job interviews send \"take-home tasks\" with malicious hooks that steal SSH keys, passwords and crypto wallets the moment you run an ordinary git command.")
                } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Label {
                    Text("**What GitStrip does.** It opens the archive and every archive inside it, and finds everything that could run on its own: git hooks and hook redirects, unsafe git settings, editor tasks, AI-assistant and package-manager settings, and files that hide code (images with data appended, PDFs with scripts, disguised programs, encoded payloads). It shows you the code as plain text and writes a cleaned copy without them. It never runs anything from the archive, and the original is never changed.")
                } icon: { Image(systemName: "checkmark.shield.fill").foregroundStyle(.green) }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .font(.callout)

            GroupBox {
                BackgroundSettingsView().frame(maxWidth: .infinity, alignment: .leading).padding(4)
            } label: {
                Label(model.watcher.isRunning ? String(localized: "Watching Downloads") : String(localized: "Automatic checks are off"), systemImage: model.watcher.isRunning ? "eye.fill" : "eye.slash")
            }
            .frame(maxWidth: 720)

            ResidualRisksBox().frame(maxWidth: 720)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Done

struct DoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let done = model.done {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let clean = done.unexpectedRemaining.isEmpty && done.kept.isEmpty
                    HStack(spacing: 14) {
                        Image(systemName: clean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(clean ? .green : .orange)
                        VStack(alignment: .leading, spacing: 4) {
                            (clean ? Text("Clean copy ready — nothing left that runs on its own") : Text("Done, but not everything was removed"))
                                .font(.title.weight(.semibold))
                            Text(verbatim: done.outputURL.path)
                                .font(.callout.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    GroupBox("Verification") {
                        VStack(alignment: .leading, spacing: 6) {
                            if done.unexpectedRemaining.isEmpty {
                                Label(done.isFolder
                                      ? String(localized: "GitStrip reopened the folder from scratch, including every nested archive, and found nothing left to strip other than what you chose to keep.")
                                      : String(localized: "GitStrip reopened the saved archive from scratch, including every nested archive, and found nothing left to strip other than what you chose to keep."),
                                      systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Label("These were still found when the result was reopened. Do not use it — drop it on GitStrip again:",
                                      systemImage: "xmark.octagon.fill")
                                    .foregroundStyle(.red)
                                ForEach(done.unexpectedRemaining, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                            }
                            if !done.kept.isEmpty {
                                Label("You chose to keep \(done.kept.count) item(s). They can still run:", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                ForEach(done.kept, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }

                    if !done.removed.isEmpty {
                        GroupBox("Removed (\(done.removed.count))") {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(done.removed, id: \.self) { Text(verbatim: "• " + $0).font(.callout.monospaced()) }
                                ForEach(done.notes, id: \.self) { Text(verbatim: $0).font(.callout).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                        }
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("**Cleaned does not mean safe to run.** Nothing in the copy runs by itself any more, but the project's own code — and the packages `npm install` downloads — run as soon as you start it, and that is where interview malware usually hides. Read the code here or in a plain text editor, and run it only inside a sandbox: a Linux container that cannot see your files, keys, passwords or wallets.")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Try It in a Sandbox…") { model.sandboxProject = done.outputURL }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    } label: {
                        Label("Before you run it", systemImage: "shippingbox")
                    }

                    if let record = model.record {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                (record.expiresAt.map { Text("GitStrip saved a record of this archive (hashes, file list and the suspicious code as plain text) until \($0.formatted(date: .abbreviated, time: .omitted)). Add who sent it and how, then save a PDF to report it to the police, the job site and your bank.") }
                                 ?? Text("GitStrip saved a record of this archive (hashes, file list and the suspicious code as plain text) until you delete it. Add who sent it and how, then save a PDF to report it to the police, the job site and your bank."))
                                    .font(.callout)
                                if model.held != nil {
                                    Text("The original is still in the holding area. We recommend deleting it permanently.")
                                        .font(.callout.weight(.semibold))
                                }
                                DisclosureGroup("Get it taken down") {
                                    TakedownLinksView(record: record).padding(.top, 4)
                                }
                                HStack {
                                    Button(record.incident.isEmpty ? String(localized: "Add Report Details…") : String(localized: "Edit Report Details…")) { model.showReportForm = true }
                                    if model.held != nil {
                                        Button("Delete Original Permanently") { model.deleteHeldPermanently() }
                                    }
                                    Button("Save PDF Report…") { model.exportPDF(record) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                        } label: {
                            Label("Evidence for a report", systemImage: "doc.text.magnifyingglass")
                        }
                    }

                    ResidualRisksBox()

                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([done.outputURL]) }
                            .controlSize(.large)
                        Button("Check Another") { model.reset() }
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(32)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Failed

struct FailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "xmark.octagon.fill").font(.system(size: 52)).foregroundStyle(.red).accessibilityHidden(true)
            Text("Could not check this").font(.title.weight(.semibold))
            Text(verbatim: message)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
                .textSelection(.enabled)
            Text("If an archive cannot be checked, treat it as unsafe: do not extract it and run git inside it.")
                .foregroundStyle(.secondary)
            if model.unreadableURL != nil {
                Text("Archives built to break scanners often still open in Archive Utility or unzip. Do not extract it another way.")
                    .foregroundStyle(.red).multilineTextAlignment(.center).frame(maxWidth: 560)
            }
            HStack {
                if model.unreadableURL != nil {
                    Button("Move to Holding Area") { model.holdUnreadable() }.controlSize(.large)
                }
                Button("Try Another") { model.reset() }.controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
