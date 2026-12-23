import AppKit
import GitStripCore
import SwiftUI

// MARK: - What GitStrip checks (generated from the loophole catalogue)

struct RulesView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What GitStrip checks").font(.title2.weight(.semibold))
                    Text("Every known way an archive can run code on your Mac, and what GitStrip does about it. This list comes from the same catalogue the scanner uses.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            List {
                ForEach(LoopholeGroup.allCases, id: \.self) { group in
                    Section(group.label) {
                        ForEach(LoopholeCatalogue.group(group), id: \.id) { LoopholeRow(loophole: $0) }
                    }
                }
            }
        }
        .frame(width: 820, height: 640)
    }
}

struct LoopholeRow: View {
    let loophole: Loophole

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: loophole.severity.symbol).foregroundStyle(loophole.severity.colour)
                Text(verbatim: loophole.title).font(.body.weight(.semibold))
                Spacer()
                Text(verbatim: loophole.handling.label.uppercased())
                    .font(.caption2.weight(.heavy))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(colour.opacity(0.22)))
            }
            Text(verbatim: loophole.risk).font(.callout)
            Text(verbatim: loophole.handlingDetail).font(.callout).foregroundStyle(.secondary)
            Text(verbatim: loophole.id).font(.caption.monospaced()).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .textSelection(.enabled)
    }

    private var colour: Color {
        switch loophole.handling {
        case .removed, .rebuilt, .refused: return .green
        case .warned: return .orange
        case .notCovered: return .red
        }
    }
}

/// The short list of what GitStrip cannot protect against, shown on the start and finish screens.
struct ResidualRisksBox: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(LoopholeCatalogue.group(.residual).prefix(4), id: \.id) { l in
                    Label { Text(verbatim: l.title + " — " + l.handlingDetail) } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    .font(.callout)
                }
                Button("See everything GitStrip checks…") { model.showRules = true }
                    .buttonStyle(.link)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: {
            Label("What GitStrip cannot do for you", systemImage: "hand.raised")
        }
    }
}

// MARK: - Evidence

struct EvidenceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var records: [EvidenceRecord] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Evidence reports").font(.title2.weight(.semibold))
                    Text("GitStrip keeps a record of every archive it checks, so you have time to report it to the police, the job site and your bank. Records hold hashes, the archive's file list and any suspicious code as plain text — never as files that can run — plus whatever you tell GitStrip about who sent it. They are encrypted, stored only on this Mac, and deleted automatically after the period below unless you keep them. Malicious originals wait in the holding area for the same time.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    RetentionSettingsView().padding(.top, 4)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()

            if let current = model.record {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: current.source.name).font(.headline)
                        (current.incident.isEmpty ? Text("No report details yet.") : Text("Report details added."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Report Details…") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.showReportForm = true }
                    }
                    Button("Save PDF…") { model.exportPDF(current) }
                }
                .padding(.horizontal, 16).padding(.top, 16)
                DisclosureGroup("Get it taken down: where to report the repository, account and sample") {
                    TakedownLinksView(record: current).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
                Divider()
            }

            HoldingAreaList()
                .padding(16)
            Divider()

            if records.isEmpty {
                Text("No evidence records.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(records) { record in
                    HStack(spacing: 10) {
                        Image(systemName: (record.overallRisk ?? .info).symbol)
                            .foregroundStyle((record.overallRisk ?? .info).colour)
                            .accessibilityLabel(Text((record.overallRisk ?? .info).label))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: record.source.name).font(.body.weight(.semibold))
                            Text(verbatim: summary(record))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Keep until I delete it", isOn: Binding(get: { record.pinned }, set: { model.setPinned(record.id, $0); reload() }))
                            .toggleStyle(.checkbox).font(.caption)
                            .help("Never delete this record or its held original automatically")
                        Button("PDF…") { model.exportPDF(latest(record)) }
                        Button("JSON…") { model.exportJSON(latest(record)) }
                        Button(role: .destructive) {
                            model.evidence.delete(record.id)
                            reload()
                        } label: { Image(systemName: "trash") }
                        .help("Delete this record now")
                        .accessibilityLabel(Text("Delete record for \(record.source.name)"))
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .frame(width: 860, height: 680)
        .onAppear { reload() }
    }

    private func latest(_ record: EvidenceRecord) -> EvidenceRecord {
        if let current = model.record, current.id == record.id { return current }
        return model.evidence.load(record.id) ?? record
    }

    private func reload() { records = model.evidence.all() }

    /// Date · finding count · flags · when it is deleted, each part translated on its own.
    private func summary(_ record: EvidenceRecord) -> String {
        var parts = [record.createdAt.formatted(date: .abbreviated, time: .shortened),
                     String(localized: "\(record.findings.count) finding(s)")]
        if record.flaggedMalicious { parts.append(String(localized: "malicious")) }
        if !record.incident.isEmpty { parts.append(String(localized: "details added")) }
        parts.append(daysLeft(record))
        return parts.joined(separator: " · ")
    }

    private func daysLeft(_ record: EvidenceRecord) -> String {
        guard let expires = record.expiresAt else { return String(localized: "kept until you delete it") }
        // The same wording as the holding area, so a record and its held file read alike.
        let hours = Int(expires.timeIntervalSinceNow / 3600)
        if hours < 24 { return hours <= 1 ? String(localized: "deleted within the hour") : String(localized: "deleted in \(hours) hours") }
        return String(localized: "deleted \(expires.formatted(date: .abbreviated, time: .omitted))")
    }
}
