import GitStripCore
import SwiftUI

extension RiskLevel {
    var colour: Color {
        switch self {
        case .info: return .blue
        case .caution: return .yellow
        case .high: return .orange
        case .critical: return .red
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
            .foregroundStyle(level == .caution ? Color.primary : level.colour)
    }
}

struct ResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let report = model.report {
            VStack(spacing: 0) {
                if model.held != nil || model.pending.count > 0 { HeldBanner() ; Divider() }
                if let note = model.linkNote {
                    Label { Text(verbatim: note).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "link") }
                        .font(.callout).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.08))
                    Divider()
                }
                SummaryBanner(report: report)
                Divider()
                if report.findings.isEmpty {
                    CleanView(report: report)
                } else {
                    HSplitView {
                        FindingListView(report: report)
                            .frame(minWidth: 300, idealWidth: 360, maxWidth: 480)
                        Group {
                            if let finding = model.selectedFinding {
                                FindingDetailView(finding: finding)
                            } else {
                                Text("Select an item to see its code.").foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                Divider()
                ActionBar(report: report)
            }
        }
    }
}

// MARK: - Banner

struct SummaryBanner: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport

    var body: some View {
        let count = report.strippable.count
        let risk = report.overallRisk
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: count == 0 ? "checkmark.shield.fill" : (risk ?? .caution).symbol)
                .font(.system(size: 34))
                .foregroundStyle(count == 0 ? .green : (risk ?? .caution).colour)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: model.source?.lastPathComponent ?? "")
                    .font(.headline)
                if count == 0 {
                    Text("Nothing found that would run on its own.")
                        .font(.title2.weight(.semibold))
                } else {
                    Text("\(count) thing(s) found that could run code on your Mac")
                        .font(.title2.weight(.semibold))
                    Text("Do not extract the original, run git in it or open it in an editor until these are stripped. Git hooks, editor tasks and AI-assistant settings run silently, with your full permissions — some on the very first git command or the moment the folder is opened.")
                        .font(.callout)
                    if !report.warnings.isEmpty {
                        Label("\(report.warnings.count) warning(s) about the archive itself — see the bottom of the list.", systemImage: "exclamationmark.bubble.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                Text(verbatim: stats)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let risk, count > 0 { RiskBadge(level: risk) }
        }
        .padding(16)
        .background((count == 0 ? Color.green : (risk ?? .caution).colour).opacity(0.10))
    }

    private var stats: String {
        var parts = [String(localized: "\(report.scannedFileCount) files"), String(localized: "\(report.repositories.count) git folder(s)")]
        if !report.nestedArchives.isEmpty { parts.append(String(localized: "\(report.nestedArchives.count) nested archive(s) opened and scanned")) }
        if report.inertSampleCount > 0 { parts.append(String(localized: "\(report.inertSampleCount) inactive .sample hook(s) — removed too when cleaning")) }
        if !report.informational.isEmpty { parts.append(String(localized: "\(report.informational.count) item(s) to read (not changed)")) }
        return parts.joined(separator: " · ")
    }
}

struct CleanView: View {
    @Environment(AppModel.self) private var model
    let report: ScanReport
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green).accessibilityHidden(true)
            Text("Nothing that runs on its own").font(.title2.weight(.semibold))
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
                (keep ? Text("KEEP") : Text("STRIP"))
                    .font(.caption2.weight(.heavy))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(keep ? Color.orange.opacity(0.25) : Color.green.opacity(0.25)))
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
            HStack {
                Text(verbatim: finding.name).font(.title2.weight(.semibold)).textSelection(.enabled)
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
            HStack(spacing: 14) {
                Label { Text(verbatim: String(localized: "Runs on: \(finding.trigger)")) } icon: { Image(systemName: "bolt.fill") }
            }
            .font(.callout.weight(.medium))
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
            .background(RoundedRectangle(cornerRadius: 10).fill(finding.risk.colour.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(finding.risk.colour.opacity(0.4)))
    }

    private var decisionButtons: some View {
        let keep = model.decisions[finding.id] == .keep
        return HStack(spacing: 10) {
            Button {
                model.decide(finding, .strip)
            } label: {
                Label(keep ? String(localized: "Strip this (recommended)") : String(localized: "Will be stripped ✓"), systemImage: "scissors")
                    .frame(minWidth: 200)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(keep ? .accentColor : .green)

            Button(role: .destructive) {
                model.decide(finding, .keep)
            } label: {
                Label(keep ? String(localized: "Kept — can still run") : String(localized: "Keep it…"), systemImage: "exclamationmark.triangle")
            }
            .controlSize(.large)
            .tint(.orange)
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

    private var codeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Contents").font(.headline)
                Spacer()
                Label("Plain text — never run by GitStrip", systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            CodeView(lines: finding.lines, flagged: finding.flaggedLines)
        }
    }
}

struct CodeView: View {
    let lines: [String]
    let flagged: [Int: RiskLevel]
    private static let maxLineLength = 5000

    var body: some View {
        let width = CGFloat(String(lines.count).count) * 8 + 12
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let number = index + 1
                HStack(alignment: .top, spacing: 8) {
                    Text(verbatim: String(number))
                        .foregroundStyle(.secondary)
                        .frame(width: width, alignment: .trailing)
                    Text(verbatim: display(line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.vertical, 1)
                .padding(.horizontal, 6)
                .background(flagged[number].map { $0.colour.opacity(0.22) } ?? Color.clear)
                .id("line-\(number)")
            }
        }
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.3)))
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

    var body: some View {
        let strip = model.toStrip.count
        let keep = model.toKeep.count
        let isArchive = model.workspace?.isArchive ?? true
        HStack(spacing: 12) {
            if report.strippable.isEmpty {
                (isArchive ? Text("Nothing to strip. You can still save a hardened copy: configs rebuilt, .sample hooks removed, executable bits cleared.")
                           : Text("Nothing to strip in this folder."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(strip) to strip · \(keep) kept")
                    .font(.callout.weight(.medium))
                if keep > 0 {
                    Label("Kept items can still run", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Button("Strip All") { model.stripAll() }
                }
            }
            Spacer()
            if model.record != nil {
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
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}

/// A strip across the top while the original sits in the holding area.
struct HeldBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            if let item = model.held {
                Image(systemName: "archivebox.fill").foregroundStyle(.white)
                Text(verbatim: String(localized: "Moved to GitStrip's holding area from \(item.originalPath). Deleting it permanently is recommended."))
                    .foregroundStyle(.white).font(.callout.weight(.semibold)).lineLimit(2)
                Spacer()
                Button("Delete Permanently") { model.deleteHeldPermanently() }
                Button("Move Back…") { model.restoreHeld() }
                Button("Report Details…") { model.showReportForm = true }
            } else {
                Spacer()
            }
            if !model.pending.isEmpty {
                Menu("\(model.pending.count) more detection(s)") {
                    ForEach(model.pending) { p in
                        Button(p.originalURL.lastPathComponent) { model.showPending(p) }
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(model.held != nil ? Color.red.opacity(0.85) : Color.orange.opacity(0.4))
    }
}
