import GitStripCore
import SwiftUI

/// Checks a repository or download link without cloning it.
struct LinkCheckView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var ref = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "link.badge.plus").font(.system(size: 32)).foregroundStyle(.blue).accessibilityHidden(true)
                Text("Check a link").font(.title2.weight(.semibold))
            }
            Text("Paste the GitHub, GitLab or Bitbucket link you were sent, or a direct link to an archive. GitStrip downloads a snapshot into a private folder and checks it — nothing is cloned, git is never run, and the project is not opened in an editor.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("https://github.com/owner/project", text: $link)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit(check)
                .accessibilityLabel("Link to check")
            TextField("Branch, tag or commit (optional — leave empty for the default branch)", text: $ref)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Branch, tag or commit")
                .accessibilityHint("Optional. Leave empty for the default branch.")
            Text("If they told you to switch to a particular branch, enter it here: scammers sometimes keep the default branch clean and hide the malicious code on another one. A cloud-drive link (Google Drive, Dropbox, OneDrive) usually leads to a web page, not the file: download the file in your browser instead, without opening it, and drop it on GitStrip.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Check Link", action: check)
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 600)
        .onAppear {
            // Offer a link already on the clipboard.
            if let s = NSPasteboard.general.string(forType: .string), s.count < 500,
               let t = try? RemoteFetch.target(for: s), t.host != .direct { link = s.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    private func check() {
        let l = link, r = ref
        dismiss()
        model.openLink(l, ref: r.isEmpty ? nil : r)
    }
}
