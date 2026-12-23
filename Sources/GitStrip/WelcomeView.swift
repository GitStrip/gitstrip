import GitStripCore
import SwiftUI

/// Shown on first launch (and from Help ▸ Welcome Guide): what GitStrip does and the choices that matter.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Page {
        let symbol: String
        let colour: Color
        let title: String
        let text: String
    }

    private let pages: [Page] = [
        Page(symbol: "shield.lefthalf.filled", colour: .blue, title: loc("Check before you open"),
             text: loc("Fake recruiters send “take-home tasks” that run malware the moment you use git, open the folder in your editor or run npm. Drop an archive or folder on GitStrip — or paste a GitHub, GitLab or Bitbucket link — before you open it. GitStrip reads it without running anything, shows you any code that would run by itself, and makes a clean copy.")),
        Page(symbol: "eye.fill", colour: .teal, title: loc("Automatic checks"),
             text: loc("GitStrip can check every new archive in your Downloads folder by itself and move malicious ones out of the way. macOS will ask once whether GitStrip may see Downloads and send notifications: allow both for this to work. You can change this at any time in Settings.")),
        Page(symbol: "archivebox.fill", colour: .red, title: loc("Holding area and evidence"),
             text: loc("Malicious files are moved to a holding area where nothing can open them. GitStrip keeps an encrypted record — the code it found, hashes, and anything you tell it about who sent it — so you can produce a PDF report for the police, the job site and your bank. Records are kept for 3 months by default, and you can keep any record until you delete it.")),
        Page(symbol: "shippingbox.fill", colour: .orange, title: loc("Cleaned is not the same as safe to run"),
             text: loc("GitStrip removes what runs by itself. The project's own code still runs when you start it — and that is where interview malware usually hides. Read the code first, and if you need to run it, use “Try It in a Sandbox”: a Linux container that cannot see your files, keys, passwords or wallets.")),
    ]

    var body: some View {
        VStack(spacing: 0) {
            let p = pages[page]
            VStack(spacing: 18) {
                Image(systemName: p.symbol)
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(p.colour)
                    .accessibilityHidden(true)
                Text(p.title).font(.title.weight(.semibold))
                Text(p.text)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 480)
                if page == 1 {
                    @Bindable var watcher = model.watcher
                    Toggle("Check new archives in Downloads automatically", isOn: $watcher.isEnabled)
                        .toggleStyle(.switch)
                }
            }
            .padding(36)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Ask for Downloads access here, beside the explanation, rather than after the first download.
            .onChange(of: page) { _, new in if new == 1 { model.watcher.checkAccess() } }

            HStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { i in
                    Circle().fill(i == page ? Color.accentColor : Color.secondary.opacity(0.35)).frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Page \(page + 1) of \(pages.count)"))
            .padding(.bottom, 12)

            Divider()
            HStack {
                Button("Skip") { finish() }
                Spacer()
                if page > 0 { Button("Back") { page -= 1 } }
                Button(page == pages.count - 1 ? loc("Get Started") : loc("Next")) {
                    if page == pages.count - 1 { finish() } else { page += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 620, height: 520)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "welcomeShown")
        model.watcher.checkAccess()
        dismiss()
    }
}
