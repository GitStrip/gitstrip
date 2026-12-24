import GitStripCore
import SwiftUI

extension RiskLevel {
    var colour: Color {
        switch self {
        case .info: return .blue
        case .caution: return Theme.verdict(.caution)
        case .high: return Theme.hook
        case .critical: return Theme.signal
        }
    }

    var symbol: String {
        switch self {
        case .info: return "info.circle.fill"
        case .caution: return "exclamationmark.circle.fill"
        case .high: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

struct RiskBadge: View {
    let level: RiskLevel
    var body: some View {
        Label(level.label, systemImage: level.symbol)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(level.colour.opacity(0.2)))
            .foregroundStyle(level.colour)
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let report = model.report {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    VerdictHeader(report: report)
                    if let note = model.linkNote {
                        Label { Text(verbatim: note).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "link") }
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
                // Leading, so that if anything is ever too wide it runs off the right, never the left.
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                if report.findings.isEmpty {
                    CleanView(report: report)
                } else {
                    HSplitView {
                        FindingListView(report: report)
                            .frame(minWidth: 220, idealWidth: 330, maxWidth: 460)
                        Group {
                            if let finding = model.selectedFinding {
                                FindingDetailView(finding: finding)
                            } else {
                                Text("Select an item to see its code.").foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.paper)
                    }
                }
                Divider()
                ActionBar(report: report)
            }
        }
    }
}

// MARK: - Verdict

/// The verdict in one line, what it means, and — when the original was moved — the only place its
/// actions appear.
struct VerdictHeader: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport

    var body: some View {
        let count = report.strippable.count
        let risk = report.overallRisk
        let name = model.source?.lastPathComponent ?? ""
        let malicious = model.isMalicious
        // Nothing to strip is not the same as safe: the danger can be on another branch, in a stash,
        // or in something GitStrip only warns about.
        let warnOnly = count == 0 && (malicious || (risk ?? .info) >= .high)
        let clean = count == 0 && !warnOnly
        VStack(alignment: .leading, spacing: 0) {
            VerdictBand(colour: clean ? Theme.safe : (malicious ? Theme.signal : Theme.verdict(risk)),
                        symbol: clean ? "checkmark.shield.fill" : (malicious ? "xmark.shield.fill" : (risk ?? .caution).symbol),
                        title: title(count: count, name: name, malicious: malicious, warnOnly: warnOnly),
                        subtitle: clean ? nil : (warnOnly
                            ? String(localized: "Nothing in its files runs on its own yet, but GitStrip found something serious that git could still put on disk. Read the warnings below before you run git in it, switch branches or open it.")
                            : String(localized: "Do not extract the original, run git in it or open it in an editor until these are stripped. Git hooks, editor tasks and AI-assistant settings run silently, with your full permissions — some on the very first git command or the moment the folder is opened."))) {
                if let risk, !clean {
                    Chip(text: risk.label, symbol: risk.symbol, tint: .white.opacity(0.25), filled: true)
                }
            }
            if model.held != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        heldText
                        Spacer(minLength: 8)
                        heldButtons
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        heldText
                        HStack(spacing: 8) { heldButtons }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous)
                    .fill(Theme.signal.opacity(0.10)))
                .padding(.horizontal, 10)
            }
            SourceLine().padding(.top, 10)
            // Wraps onto more lines in a narrow window rather than widening the page.
            FlowLayout {
                ForEach(stats, id: \.self) { Chip(text: $0) }
                if !model.pending.isEmpty {
                    Menu("\(model.pending.count) more detection(s)") {
                        ForEach(model.pending) { p in
                            Button(p.originalURL.lastPathComponent) { model.showPending(p) }
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(.top, 10)
            if !report.warnings.isEmpty {
                Label("\(report.warnings.count) warning(s) about the archive itself — see the bottom of the list.", systemImage: "exclamationmark.bubble.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.signal)
                    .padding(.top, 6)
            }
        }
    }

    private var heldText: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill").foregroundStyle(Theme.signal)
            VStack(alignment: .leading, spacing: 1) {
                Text("GitStrip has moved it out of the way.").font(.callout.weight(.semibold))
                // Where it came from is on the line below, in full.
                Text("Moved to GitStrip's holding area. Deleting it permanently is recommended.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 180, idealWidth: 260, maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var heldButtons: some View {
        Button("Delete Permanently") { model.deleteHeldPermanently() }
        Button("Move Back…") { model.restoreHeld() }
        Button("Report it") { model.showHeldNotice = true }
            .buttonStyle(.borderedProminent).tint(Theme.signal)
    }

    private func title(count: Int, name: String, malicious: Bool, warnOnly: Bool) -> String {
        if malicious { return String(localized: "\(name) is malicious") }
        if warnOnly { return String(localized: "Read the warnings before you use this") }
        if count == 0 { return String(localized: "Nothing found that would run on its own.") }
        return String(localized: "\(count) thing(s) found that could run code on your Mac")
    }

    private var stats: [String] {
        var parts = [String(localized: "\(report.scannedFileCount) files"), String(localized: "\(report.repositories.count) git folder(s)")]
        if !report.nestedArchives.isEmpty { parts.append(String(localized: "\(report.nestedArchives.count) nested archive(s) opened and scanned")) }
        if report.inertSampleCount > 0 { parts.append(String(localized: "\(report.inertSampleCount) inactive .sample hook(s) — removed too when cleaning")) }
        if !report.informational.isEmpty { parts.append(String(localized: "\(report.informational.count) item(s) to read (not changed)")) }
        return parts
    }
}

struct CleanView: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(Theme.safe).accessibilityHidden(true)
            Text("Nothing that runs on its own").font(Theme.display(26)).foregroundStyle(Theme.ink)
            Text(report.nestedArchives.isEmpty
                 ? String(localized: "No hooks, hook redirects, unsafe git settings, editor or AI-assistant auto-run files, or files hiding code were found.")
                 : String(localized: "No hooks, hook redirects, unsafe git settings, editor or AI-assistant auto-run files, or files hiding code were found, including inside \(report.nestedArchives.count) nested archive(s)."))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            Text("GitStrip cannot tell whether the project's own code is malicious, and in fake interviews that is where malware usually hides. Read package.json scripts and start-up code, and run it only in a sandbox — a Linux container that cannot see your files, keys, passwords or wallets.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            if let source = model.workspace?.source {
                Button("Try It in a Sandbox…") { model.sandboxProject = source }
                    .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - List

struct FindingListView: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedID) {
            section(report.gitFindings, String(localized: "Git would run these — stripped by default"))
            section(report.toolingFindings, String(localized: "Editor, AI and tool settings — stripped by default"))
            section(report.contentFindings, String(localized: "Files that hide code — stripped by default"))
            section(report.informational, String(localized: "Read before running — warnings, not changed"))
        }
        .listStyle(.sidebar)
    }
}

extension FindingListView {
    @ViewBuilder
    func section(_ findings: [Finding], _ title: String) -> some View {
        if !findings.isEmpty {
            Section {
                ForEach(findings) { FindingRow(finding: $0).tag($0.id) }
            } header: {
                Text(verbatim: "\(title) (\(findings.count))")
            }
        }
    }
}

struct FindingRow: View {
    @Environment(AppModel.self) private var model
    let finding: Finding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: finding.risk.symbol)
                .foregroundStyle(finding.risk.colour)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: finding.name).font(.body.weight(.semibold)).lineLimit(1)
                Text(verbatim: finding.location)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if finding.strippable {
                let keep = model.decisions[finding.id] == .keep
                Image(systemName: keep ? "exclamationmark.triangle.fill" : "scissors")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(keep ? Theme.hook : Theme.safe)
                    .help(keep ? String(localized: "Kept — can still run") : String(localized: "Will be stripped"))
            } else {
                (finding.kind == .archiveWarning ? Text("WARNING") : Text("READ"))
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(finding.kind == .archiveWarning ? Color.red : Color.secondary)
            }
        }
        .padding(.vertical, 3)
        // VoiceOver reads one sentence per row; the risk is spoken, not only shown as a colour.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var accessibilityText: String {
        let state = finding.strippable
            ? (model.decisions[finding.id] == .keep ? String(localized: "Will be kept") : String(localized: "Will be stripped"))
            : (finding.kind == .archiveWarning ? String(localized: "Warning") : String(localized: "Read only"))
        return String(localized: "\(finding.risk.label): \(finding.name), \(finding.location). \(state)")
    }
}

// MARK: - Detail

struct FindingDetailView: View {
    @Environment(AppModel.self) private var model
    let finding: Finding

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    explanation
                    if finding.strippable { decisionButtons }
                    if finding.kind == .gitHistory, finding.absolutePath.scheme?.hasPrefix("http") == true,
                       !finding.uncheckedBranches.isEmpty || finding.loopholeID == "git-history-unchecked" {
                        UncheckedBranchesView(link: finding.absolutePath.absoluteString, branches: finding.uncheckedBranches)
                    }
                    if !finding.indicators.isEmpty { indicatorList(proxy) }
                    codeSection
                }
                .padding(18)
            }
            .id(finding.id)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: finding.name).font(Theme.display(24)).foregroundStyle(Theme.ink).textSelection(.enabled)
                RiskBadge(level: finding.risk)
                Spacer()
            }
            Text(verbatim: finding.kind.label + " · " + finding.location)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(verbatim: String(localized: "Rule: \(finding.loophole.title) (\(finding.loopholeID)) — \(actionText)"))
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Label { Text(verbatim: String(localized: "Runs on: \(finding.trigger)")) } icon: { Image(systemName: "bolt.fill") }
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.hook)
            facts
        }
    }

    private var actionText: String {
        switch finding.action {
        case .delete: return String(localized: "stripping deletes it")
        case .replaceWithEmptyFolder: return String(localized: "stripping replaces the link with an empty folder (git's default)")
        case .rebuildConfig: return String(localized: "stripping rebuilds it from GitStrip's safe list")
        case .none: return String(localized: "not changed by GitStrip")
        }
    }

    private var facts: some View {
        var items: [String] = []
        if finding.byteSize > 0 { items.append(ByteCountFormatter.string(fromByteCount: Int64(finding.byteSize), countStyle: .file)) }
        if case .gitHook = finding.kind, finding.isKnownHook {
            items.append(finding.isExecutable ? String(localized: "executable — git will run it")
                                              : String(localized: "not marked executable — git skips it for now, but one chmod makes it live"))
        }
        if let target = finding.symlinkTarget { items.append(String(localized: "link → \(target)")) }
        if finding.isBinary { items.append(String(localized: "compiled program — cannot be read as text")) }
        if finding.isTruncated { items.append(String(localized: "very large — only the first 2 MB is shown")) }
        if !finding.sha256.isEmpty { items.append("SHA-256 \(finding.sha256.prefix(16))…") }
        return Text(verbatim: items.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var explanation: some View {
        Text(verbatim: finding.summary)
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, style: .continuous)
                    .fill(finding.risk.colour).frame(width: 4)
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.rule))
    }

    private var decisionButtons: some View {
        let keep = model.decisions[finding.id] == .keep
        let buttons = Group {
            Button {
                model.decide(finding, .strip)
            } label: {
                Label(keep ? String(localized: "Strip this (recommended)") : String(localized: "Will be stripped ✓"), systemImage: "scissors")
                    .frame(minWidth: 180)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(keep ? Theme.ink : Theme.safe)

            Button(role: .destructive) {
                model.decide(finding, .keep)
            } label: {
                Label(keep ? String(localized: "Kept — can still run") : String(localized: "Keep it…"), systemImage: "exclamationmark.triangle")
            }
            .controlSize(.large)
            .tint(Theme.hook)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 8) { buttons }
        }
    }

    private func indicatorList(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("What GitStrip noticed").font(.headline)
            Text("Hover over an item for an explanation. Click a line number to jump to it.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(finding.indicators) { indicator in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: indicator.severity.symbol).foregroundStyle(indicator.severity.colour)
                    Text(verbatim: indicator.title).font(.callout.weight(.semibold))
                    ForEach(indicator.lines.prefix(10), id: \.self) { line in
                        Button(String(line)) {
                            withAnimation { proxy.scrollTo("line-\(line)", anchor: .center) }
                        }
                        .buttonStyle(.link)
                        .font(.caption.monospaced())
                    }
                    if indicator.lines.count > 10 {
                        Text("+\(indicator.lines.count - 10)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .help(indicator.detail)
            }
        }
    }

    /// The first thing GitStrip noticed on each line, shown in the code's margin.
    private var notes: [Int: String] {
        var result: [Int: String] = [:]
        for indicator in finding.indicators {
            for line in indicator.lines where result[line] == nil { result[line] = indicator.title }
        }
        return result
    }

    private var codeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Contents").font(.headline)
                Spacer()
                Label("Plain text — never run by GitStrip", systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            CodeView(lines: finding.lines, flagged: finding.flaggedLines, notes: notes)
        }
    }
}

/// Code as plain text in a dark panel, so it reads as code rather than a document. Lines GitStrip
/// flagged get a coloured bar in the gutter and, in the margin, what was noticed there.
struct CodeView: View {
    let lines: [String]
    let flagged: [Int: RiskLevel]
    var notes: [Int: String] = [:]
    private static let maxLineLength = 5000

    var body: some View {
        let width = CGFloat(String(lines.count).count) * 8 + 10
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let number = index + 1
                let risk = flagged[number]
                HStack(alignment: .top, spacing: 0) {
                    Rectangle().fill(risk?.colour ?? .clear).frame(width: 3)
                    Text(verbatim: String(number))
                        .foregroundStyle(risk == nil ? Theme.codeGutter : risk!.colour)
                        .frame(width: width, alignment: .trailing)
                        .padding(.trailing, 12)
                    Text(verbatim: display(line))
                        .foregroundStyle(Theme.codeText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    if let note = notes[number] {
                        Text(verbatim: note)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill((risk ?? .caution).colour.opacity(0.28)))
                            .foregroundStyle(.white)
                            .padding(.leading, 8).padding(.trailing, 8)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.vertical, 1.5)
                .background(risk.map { $0.colour.opacity(0.16) } ?? Color.clear)
                .id("line-\(number)")
            }
        }
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.codeBackground))
        .environment(\.colorScheme, .dark)
    }

    private func display(_ line: String) -> String {
        guard line.count > Self.maxLineLength else { return line }
        return String(line.prefix(Self.maxLineLength)) + String(localized: "  … [line continues for \(line.count - Self.maxLineLength) more characters]")
    }
}

// MARK: - Action bar

struct ActionBar: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport

    private var isArchive: Bool { model.workspace?.isArchive ?? true }

    var body: some View {
        // One row when there is room; in a narrow window the status goes above the buttons.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                status.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                buttons
            }
            VStack(alignment: .leading, spacing: 10) {
                status.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    @ViewBuilder private var status: some View {
        let strip = model.toStrip.count
        let keep = model.toKeep.count
        if report.strippable.isEmpty {
            (isArchive ? Text("Nothing to strip. You can still save a hardened copy: configs rebuilt, .sample hooks removed, executable bits cleared.")
                       : Text("Nothing to strip in this folder."))
                .font(.callout)
                .foregroundStyle(.secondary)
                // Wraps rather than asking for a whole line, so the buttons can stay beside it.
                .frame(minWidth: 220, idealWidth: 320, maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 12) {
                Text("\(strip) to strip · \(keep) kept")
                    .font(.callout.weight(.medium))
                if keep > 0 {
                    Label("Kept items can still run", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Button("Strip All") { model.stripAll() }
                }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if model.record != nil && model.held == nil {
            Button { model.showReportForm = true } label: { Label("Report Details…", systemImage: "person.text.rectangle") }
                .help("Who sent it and how, screenshots, and the PDF report for the police")
        }
        if model.held == nil, model.isMalicious, model.workspace?.isArchive == false {
            Button("Move Folder to Holding Area") { model.holdOriginal() }
        }
        Button("Start Over") { model.reset() }
        if !report.strippable.isEmpty || isArchive {
            Button {
                model.stripAndSave()
            } label: {
                Label(isArchive ? String(localized: "Strip & Save Clean Copy…") : String(localized: "Strip in Place…"), systemImage: "scissors")
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Theme.ink)
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// The other branches of a linked repository that GitStrip did not check, each with a button that
/// checks just that branch. The scammer names the branch ("now git checkout docs"), so a search box
/// finds it in a long list, and a name that is not listed can be checked too.
struct UncheckedBranchesView: View {
    @Environment(AppModel.self) private var model
    let link: String
    let branches: [String]
    @State private var search = ""

    private static let shown = 40

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [String] {
        query.isEmpty ? branches : branches.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Check a branch").font(.headline)
            Text(branches.isEmpty
                 ? "If you were told to switch to a branch, type its name to check it before you use it."
                 : "If you were told to switch to one of these branches, check it before you use it. Only that branch is downloaded and checked.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField(branches.isEmpty ? "Branch name" : "Find or type a branch name", text: $search)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit { if !query.isEmpty { check(matches.count == 1 ? matches[0] : query) } }
                .accessibilityLabel("Branch name")
            if !query.isEmpty, !branches.contains(query) {
                row(query, note: String(localized: "not in the list"))
            }
            ForEach(matches.prefix(Self.shown), id: \.self) { row($0) }
            if matches.count > Self.shown {
                Text("\(matches.count - Self.shown) more — type part of the name to find one.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.rule))
    }

    private func row(_ name: String, note: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(verbatim: name).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            if let note { Text(verbatim: note).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button("Check") { check(name) }
                .accessibilityLabel(Text("Check branch \(name)"))
        }
    }

    private func check(_ name: String) {
        model.openLink(link, ref: name, checkOtherBranches: false)
    }
}

/// Exactly what was checked: the full path, or the link and branch, selectable so it can be copied.
struct SourceLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let (symbol, text, reveal) = describe()
        if let text {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(verbatim: text)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(text)
                Spacer(minLength: 8)
                if let reveal {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
                        .controlSize(.small)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Checked: \(text)"))
        }
    }

    /// The symbol, the text, and the file to show in Finder (none for links and for held files,
    /// which are only reached through the holding area's own buttons).
    private func describe() -> (String, String?, URL?) {
        if let link = model.record?.fetchedFrom {
            let branch = model.record?.fetchedRef.map { String(localized: "branch \($0)") } ?? String(localized: "default branch")
            return ("link", "\(link) (\(branch))", nil)
        }
        if let held = model.held { return ("archivebox", held.originalPath.tildePath, nil) }
        guard let source = model.source else { return ("doc", nil, nil) }
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder)
        return (isFolder.boolValue ? "folder" : "doc", source.path.tildePath, source)
    }
}

extension String {
    /// A path with the home folder written as ~, so it is shorter and does not show the account name.
    var tildePath: String { (self as NSString).abbreviatingWithTildeInPath }
}
