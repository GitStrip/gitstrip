import AppKit
import GitStripCore
import SwiftUI

/// "Try it safely": runs the cleaned project inside a container instead of on the Mac, and shows
/// the container's output in this window.
struct SandboxView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: URL

    @State private var installed: [Sandbox.Installed] = []
    @State private var runtime: Sandbox.Installed?
    @State private var image = Sandbox.images[0]
    @State private var network = true
    @State private var preparing = false
    @State private var error: String?
    @State private var prepared: Sandbox.Prepared?
    @State private var command = ""
    @State private var reply = ""
    @State private var runner = SandboxRunner()

    private var options: Sandbox.Options { Sandbox.Options(image: image, network: network) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "shippingbox.fill").font(.system(size: 36)).foregroundStyle(.teal)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Try the project in a sandbox").font(.title2.weight(.semibold))
                    Text(verbatim: project.lastPathComponent).font(.callout.monospaced()).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()

            if let prepared {
                runPane(prepared).padding(20)
            } else {
                ScrollView { setupPane.padding(20) }
            }

            Divider()
            HStack {
                if prepared != nil {
                    settingsSummary.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { runner.stop(); dismiss() }
                if prepared == nil && !installed.isEmpty {
                    Button(preparing ? String(localized: "Setting Up…") : String(localized: "Set Up Sandbox")) { setUp() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(preparing || runtime == nil)
                }
            }
            .padding(14)
        }
        .frame(width: 760, height: 620)
        .onAppear {
            installed = Sandbox.detect()
            runtime = installed.first
        }
        .onDisappear { runner.stop() }
        .onChange(of: runtime) { _, value in if value?.supportsNoNetwork == false { network = true } }
    }

    // MARK: Before the sandbox is set up

    private var setupPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("**Cleaned does not mean safe to run.** GitStrip removed everything that runs *by itself*, but the project's own code — and the packages `npm install` downloads — run as soon as you start it. In fake interviews that is where the malware usually is.")
                .fixedSize(horizontal: false, vertical: true)
            Text("A sandbox runs it inside a Linux container instead. The container sees only a copy of the cleaned project: not your home folder, keychain, SSH keys, git credentials, browser passwords or crypto wallets. GitStrip runs the commands you choose inside it and shows the output here, and the project's web server is reachable from your browser on this Mac only.")
                .fixedSize(horizontal: false, vertical: true)

            if installed.isEmpty {
                NoRuntimeView()
            } else {
                GroupBox {
                    settingsControls.padding(6)
                } label: {
                    Label("Sandbox settings", systemImage: "gearshape")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        bullet("Each run gets a new container, deleted when the command ends or you press Stop. The project copy stays in GitStrip's Sandboxes folder, and is checked again after each run: hooks, editor tasks and other auto-run files the project wrote into it are removed.")
                        bullet("Treat that copy as untrusted afterwards: code in the container can change it. Do not run git, npm or an editor on it from your Mac. Drop it on GitStrip to check it again if you need to.")
                        bullet("With internet access, malicious code can still download more code and contact its owners. It finds nothing of yours to steal, but do not type passwords or paste keys into the sandbox.")
                        bullet("Need to change the code? Read it in GitStrip or a plain text editor (TextEdit, not an IDE), or change it inside the container with a command such as sed.")
                    }
                    .font(.callout)
                    .padding(6)
                } label: {
                    Label("Good to know", systemImage: "info.circle")
                }
            }

            if let error {
                Text(verbatim: error).foregroundStyle(.red).textSelection(.enabled)
            }
        }
    }

    private var settingsControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Run with", selection: $runtime) {
                ForEach(installed) { Text($0.runtime.name).tag(Optional($0)) }
            }
            .accessibilityLabel("Run with")
            Picker("Image", selection: $image) {
                ForEach(Sandbox.images) { Text($0.name).tag($0) }
            }
            .accessibilityLabel("Image")
            Toggle("Allow internet access (needed for npm install and similar)", isOn: $network)
                .disabled(!(runtime?.supportsNoNetwork ?? true))
            if !network {
                Text("With no network the project cannot download packages, but it cannot contact anyone either. Its web server is not published.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if runtime?.runtime == .builtIn {
                Text("Nothing to install: GitStrip starts a new Linux virtual machine for each run, with its own kernel. The first run downloads a Linux kernel and the image, which can take a few minutes; later runs start in seconds.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if runtime?.runtime == .appleContainer {
                Text("Apple's container tool runs each container in its own lightweight virtual machine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var settingsSummary: Text {
        Text(verbatim: "\(runtime?.runtime.name ?? "") · \(image.name) · \(network ? String(localized: "internet on") : String(localized: "no internet"))")
    }

    // MARK: Running commands

    private func runPane(_ prepared: Sandbox.Prepared) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Commands run in **\(prepared.workdir)** inside the container, with none of your Mac's files, keys or accounts. Start with installing the packages, then start the project.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Command", text: $command)
                    .font(.body.monospaced())
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { run(prepared) }
                    .disabled(runner.isRunning)
                    .accessibilityLabel("Command to run in the sandbox")
                if runner.isRunning {
                    Button("Stop", role: .destructive) { runner.stop() }
                } else {
                    Button("Run in Sandbox") { run(prepared) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack(spacing: 6) {
                Text("Try:").font(.caption).foregroundStyle(.secondary)
                ForEach(suggestions(prepared), id: \.self) { suggestion in
                    Button(suggestion) { command = suggestion }
                        .buttonStyle(.bordered).controlSize(.small).font(.caption.monospaced())
                        .disabled(runner.isRunning)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(verbatim: runner.output.isEmpty ? String(localized: "Output appears here.") : runner.output)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(runner.output.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                .onChange(of: runner.output) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .accessibilityLabel("Sandbox output")
            }

            if runner.isRunning {
                HStack {
                    TextField("Reply to a question from the command (for example y)", text: $reply)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { runner.send(reply); reply = "" }
                        .accessibilityLabel("Reply to the command")
                    Button("Send") { runner.send(reply); reply = "" }
                }
                .font(.caption)
            }

            HStack(spacing: 12) {
                if runner.isRunning && !runner.publishedPorts.isEmpty
                    && (runtime?.runtime != .builtIn || runner.host != "127.0.0.1") {
                    Text("Open in your browser:").font(.caption)
                    ForEach(runner.publishedPorts, id: \.self) { port in
                        if let url = URL(string: "http://\(runner.host):\(port)") {
                            Link(String("\(runner.host):\(port)"), destination: url).font(.caption.monospaced())
                        }
                    }
                }
                Spacer()
                Menu("More") {
                    Button("Copy Output") { copy(runner.output) }
                    Button("Clear Output") { runner.clear() }.disabled(runner.isRunning)
                    Divider()
                    Button("Copy Command for an Interactive Shell") { copy(Sandbox.shellCommand(prepared.script)) }
                    Button("Show Sandbox Folder") {
                        // Re-check first: a session started from Terminal could have left hooks or editor tasks in the copy.
                        let project = prepared.project, folder = prepared.folder
                        Task.detached {
                            _ = try? Sandbox.recleanAfterRun(project)
                            await MainActor.run { _ = NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        }
                    }
                    .disabled(runner.isRunning)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    private func suggestions(_ prepared: Sandbox.Prepared) -> [String] {
        var list = [prepared.suggestedCommand]
        for extra in ["ls -la", "cat package.json"] where !list.contains(extra) { list.append(extra) }
        return list
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "circle.fill").font(.system(size: 5)).accessibilityHidden(true) }
    }

    private func run(_ prepared: Sandbox.Prepared) {
        guard let runtime, !runner.isRunning else { return }
        let line = command.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        runner.run(prepared, installed: runtime, options: options, command: line)
    }

    private func setUp() {
        guard let runtime else { return }
        preparing = true
        error = nil
        let options = self.options
        let project = self.project
        Task {
            do {
                let result = try await Task.detached {
                    try Sandbox.prepare(cleaned: project, name: ArchiveTool.splitName(project).base, installed: runtime, options: options)
                }.value
                command = result.suggestedCommand
                prepared = result
            } catch {
                self.error = error.localizedDescription
            }
            preparing = false
        }
    }
}

/// Shown when no container tool is installed.
struct NoRuntimeView: View {
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("No container tool is installed on this Mac. macOS cannot run Linux containers by itself, so install one of these free tools, then come back:")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Sandbox.installOptions, id: \.name) { option in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(option.name).fontWeight(.semibold)
                            if let url = URL(string: option.url) { Link("Get it", destination: url) }
                        }
                        Text(option.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Text("**Without a container tool:** do not run the project on this Mac. Use a cloud development environment that has none of your accounts signed in, or a throwaway virtual machine (for example UTM with a fresh Linux install). Never run it on a work laptop.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        } label: {
            Label("Install a container tool", systemImage: "arrow.down.circle")
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
