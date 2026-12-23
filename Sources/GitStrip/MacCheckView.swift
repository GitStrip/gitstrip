import AppKit
import GitStripCore
import SwiftUI

/// Read-only check of this Mac for traces of fake-interview malware.
struct MacCheckView: View {
    @Environment(AppModel.self) private var model
    @State private var running = false
    @State private var result: MacCheck.Result?
    @State private var added = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "stethoscope").font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.safe).frame(width: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Check this Mac").font(Theme.display(28)).foregroundStyle(Theme.ink)
                    Text("Looks for traces of the malware used in fake-interview scams (BeaverTail, InvisibleFerret, GolangGhost, FlexibleFerret and malicious VS Code tasks). It only reads — it changes nothing and needs no password. It is not an antivirus: finding nothing does not prove the Mac is clean.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: 760, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 16)
            Divider()

            Group {
                if running {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Checking… macOS may ask whether GitStrip can see Documents, Desktop and Downloads: it reads them only to find projects that run code when opened.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let result {
                    List {
                        Section {
                            Label {
                                Text(result.summary).fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: result.worst == .known ? "xmark.octagon.fill" : result.worst == .review ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(result.worst == .known ? .red : result.worst == .review ? .orange : .green)
                            }
                            .font(.body.weight(.semibold))
                        }
                        if !result.items.isEmpty {
                            Section("Found") {
                                ForEach(result.items) { item in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.level.label.uppercased())
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(item.level == .known ? .red : item.level == .review ? .orange : .secondary)
                                        Text(verbatim: item.title).font(.body.weight(.semibold))
                                        Text(verbatim: item.detail).font(.callout).foregroundStyle(.secondary)
                                        if let path = item.path {
                                            Button(path) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                                                .buttonStyle(.link).font(.caption.monospaced())
                                                .help("Show in Finder (does not open it)")
                                        }
                                    }
                                    .textSelection(.enabled)
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                        Section("What was checked") {
                            ForEach(result.checks, id: \.self) { Text($0).font(.callout) }
                        }
                        if result.worst == .known {
                            Section {
                                Button("What to do now…") { model.showIncidentHelp = true }
                            }
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Text("Takes a few seconds.").foregroundStyle(.secondary)
                        Button("Check This Mac") { run() }.controlSize(.large).buttonStyle(.borderedProminent).tint(Theme.ink).keyboardShortcut(.defaultAction)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider()
            HStack {
                if let result {
                    Button("Copy Results") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text(result), forType: .string)
                    }
                    if let record = model.record {
                        Button(added ? String(localized: "Added to the Report") : String(localized: "Add to Report for \(record.source.name)")) {
                            var r = record
                            r.macCheck = result
                            model.updateRecord(r)
                            added = true
                        }
                        .disabled(added)
                    }
                    Button("Check Again") { run() }
                }
                Spacer()
            }
            .padding(14)
        }
    }

    private func run() {
        running = true
        added = false
        Task {
            result = await Task.detached(priority: .userInitiated) { MacCheck.run() }.value
            running = false
        }
    }

    private func text(_ r: MacCheck.Result) -> String {
        var lines = [String(localized: "GitStrip Mac check — \(r.ranAt.formatted(date: .long, time: .shortened))"), r.summary, ""]
        for i in r.items { lines.append("[\(i.level.label)] \(i.title)\n  \(i.detail)\(i.path.map { "\n  \($0)" } ?? "")") }
        lines.append("\n" + String(localized: "Checked:"))
        lines += r.checks.map { "- " + $0 }
        return lines.joined(separator: "\n")
    }
}

/// Where to report the attack so it is taken down, for the current record.
struct TakedownLinksView: View {
    let record: EvidenceRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Takedown.relevant(for: record)) { d in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(d.name).fontWeight(.semibold)
                        if let url = URL(string: d.url) { Link("Open", destination: url) }
                    }
                    Text(d.what).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
    }
}
