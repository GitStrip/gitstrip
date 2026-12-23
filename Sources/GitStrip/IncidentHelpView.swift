import GitStripCore
import SwiftUI

/// Practical steps for someone who already ran git or npm inside a suspicious project.
struct IncidentHelpView: View {
    @Environment(AppModel.self) private var model

    private let steps: [(String, String)] = [
        (loc("Stop using the project"),
         loc("Do not run any more git, npm or editor commands inside it. Move the folder somewhere you will not open by accident, or delete it once you have kept a copy for evidence (zipped, never extracted).")),
        (loc("Disconnect anything valuable first"),
         loc("If you hold crypto, move funds to a brand-new wallet created on a different, clean device. Wallet theft usually happens within minutes, so do this before anything else.")),
        (loc("Change passwords and revoke tokens — from another device"),
         loc("Assume everything saved in your browsers is known: change those passwords and sign out of all sessions. Revoke and reissue GitHub/GitLab tokens, SSH keys (remove the old public key from every service), npm tokens, cloud keys (AWS, GCP, Azure) and API keys in .env files.")),
        (loc("Look for anything left behind"),
         loc("Check ~/Library/LaunchAgents, /Library/LaunchAgents and /Library/LaunchDaemons for unfamiliar files; run crontab -l; check ~/.zshrc, ~/.zprofile, ~/.bashrc and ~/.bash_profile for lines you did not add; check System Settings → General → Login Items. Look in your home folder and /tmp for odd hidden folders and node or python processes in Activity Monitor.")),
        (loc("Scan the Mac"),
         loc("Use “Check This Mac” below for traces of the malware families used in these scams, then run a reputable macOS malware scanner as well. If you find something, or you are unsure, the safest option is to back up your documents (not applications or dotfiles) and reinstall macOS.")),
        (loc("Turn on extra protection"),
         loc("Enable two-factor authentication everywhere (preferably passkeys or a hardware key) and watch for login alerts and unexpected repository activity for the next few weeks.")),
        (loc("Report it"),
         loc("Report the fake recruiter and company to the job site or LinkedIn, and to the police or fraud service for your country (below). If it involved your employer's machine or accounts, tell their security team straight away.")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                PageHeader(title: "Already ran code from a suspicious project?",
                           subtitle: "Practical first steps. This is general guidance, not a substitute for professional help.",
                           symbol: "cross.case.fill", tint: Theme.signal)
                    .padding(.horizontal, 32).padding(.top, 28)
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button("Check This Mac…") { model.showMacCheck = true }
                        Text("A read-only look for known traces of this malware.").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text(verbatim: "\(index + 1)")
                                .font(.headline)
                                .frame(width: 28, height: 28)
                                .foregroundStyle(Theme.signal)
                                .overlay(Circle().strokeBorder(Theme.signal, lineWidth: 1.5))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(step.0).font(.headline)
                                Text(step.1).font(.callout).textSelection(.enabled)
                            }
                        }
                    }
                    GroupBox {
                        ReportingContactsView().padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Label("Where to report", systemImage: "building.columns")
                    }
                }
                .padding(.horizontal, 32).padding(.vertical, 20)
                .frame(maxWidth: 880, alignment: .leading)
            }
        }
    }
}
