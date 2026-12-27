import Foundation

/// What GitStrip does about a loophole.
public enum Handling: String, Sendable, CaseIterable {
    /// The file, folder or link is deleted from the cleaned copy.
    case removed = "Removed"
    /// The file is rewritten from a safe list (git config).
    case rebuilt = "Rebuilt"
    /// GitStrip refuses to open the archive.
    case refused = "Refused"
    /// Shown to the user, not changed.
    case warned = "Warned"
    /// Not something GitStrip can detect or fix. Always listed so users know.
    case notCovered = "Not covered"

    /// The name shown in the app. `rawValue` stays English for rules.json and the README.
    public var label: String {
        switch self {
        case .removed: return loc("Removed")
        case .rebuilt: return loc("Rebuilt")
        case .refused: return loc("Refused")
        case .warned: return loc("Warned")
        case .notCovered: return loc("Not covered")
        }
    }
}

public enum LoopholeGroup: String, Sendable, CaseIterable {
    case git = "Git"
    case archive = "Archives"
    case tooling = "Editors, AI assistants and tools"
    case content = "Files that hide code"
    case residual = "Residual risks"

    /// The name shown in the app. `rawValue` stays English for rules.json and the README.
    public var label: String {
        switch self {
        case .git: return loc("Git")
        case .archive: return loc("Archives")
        case .tooling: return loc("Editors, AI assistants and tools")
        case .content: return loc("Files that hide code")
        case .residual: return loc("Residual risks")
        }
    }
}

/// One way that code could run, or hide, when you open a downloaded project.
///
/// This catalogue is the single list of everything GitStrip knows about. Every finding the scanner
/// makes names one of these by `id`. The README tables and the app's "What GitStrip checks" panel are
/// generated from it, and a test fails if the README misses one. See CONTRIBUTING.md to add one.
public struct Loophole: Sendable, Identifiable, Hashable {
    public let id: String
    public let group: LoopholeGroup
    public let title: String
    /// Why it is dangerous, in plain words.
    public let risk: String
    /// What GitStrip does about it.
    public let handling: Handling
    public let handlingDetail: String
    public let severity: RiskLevel
}

public enum LoopholeCatalogue {
    public static func get(_ id: String) -> Loophole {
        guard let found = byID[id] else { preconditionFailure("Unknown loophole id \(id) — add it to LoopholeCatalogue.all") }
        return found
    }

    public static func exists(_ id: String) -> Bool { byID[id] != nil }

    private static let byID: [String: Loophole] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func group(_ group: LoopholeGroup) -> [Loophole] { all.filter { $0.group == group } }

    public static let all: [Loophole] = [
        // MARK: Git
        Loophole(id: "git-hook", group: .git, title: loc("Hook files in a git folder"),
                 risk: loc("Git runs files in .git/hooks automatically on commit, checkout, merge, push and more, as you, without asking. Git never copies hooks when cloning, so a hook inside a download was put there on purpose."),
                 handling: .removed, handlingDetail: loc("Every file in every hooks folder is deleted (including .sample files and hidden helpers), leaving an empty hooks folder — the same as a repository with no hooks."),
                 severity: .caution),
        Loophole(id: "git-hooks-symlink", group: .git, title: loc("Hooks folder or hook file is a symbolic link"),
                 risk: loc("If .git/hooks is a link to an ordinary project folder (for example docs/img), git runs whatever is in that folder, while .git/hooks looks empty to anyone who only lists it."),
                 handling: .removed, handlingDetail: loc("The link is deleted and replaced with an empty, real hooks folder."),
                 severity: .critical),
        Loophole(id: "git-symlink", group: .git, title: loc("Other symbolic links inside a git folder"),
                 risk: loc("Git does not create links inside .git. A linked config, HEAD or objects folder can make git read settings or files from elsewhere."),
                 handling: .removed, handlingDetail: loc("Every symbolic link inside a git folder is deleted. A deleted config is re-created from the safe list."),
                 severity: .high),
        Loophole(id: "git-folder-symlink", group: .git, title: loc(".git is a symbolic link"),
                 risk: loc("A project whose .git is a link uses whatever git folder the link points at — including its hooks and config."),
                 handling: .removed, handlingDetail: loc("The link is deleted, so git no longer treats the folder as a repository."),
                 severity: .high),
        Loophole(id: "git-link-outside", group: .git, title: loc(".git file or commondir pointing outside the archive"),
                 risk: loc("Worktrees and submodules use a small file (gitdir: … or commondir) to point at their git folder. If that is outside the archive, its hooks cannot be checked."),
                 handling: .removed, handlingDetail: loc("The pointer file is deleted."),
                 severity: .high),
        Loophole(id: "git-config", group: .git, title: loc("Repository config settings that run commands"),
                 risk: loc("Many git settings run programs: core.hooksPath, core.fsmonitor, core.sshCommand, core.pager, core.editor, credential.helper, filter drivers, diff and merge drivers, shell aliases, gpg.program, include.path and more — and core.worktree can point checkout at a folder outside the project (for example your home folder, to drop a new ~/.zshrc). New ones appear in new git versions."),
                 handling: .rebuilt, handlingDetail: loc("Every repository config is rewritten from a short safe list (repository format, remotes, branches, submodule URLs and a few core switches). Anything not on the list is dropped, so settings GitStrip has never heard of are removed too. Unsafe remote URLs (ext::, option injection) are dropped."),
                 severity: .high),
        Loophole(id: "git-config-formatting", group: .git, title: loc("Config written in an unusual way"),
                 risk: loc("Git accepts settings on the same line as their [section] header, values continued across lines with a backslash, and a byte-order mark. Simple scanners miss settings written like this."),
                 handling: .rebuilt, handlingDetail: loc("GitStrip's parser follows git's rules for these forms, and the rebuilt config is written in plain one-setting-per-line form."),
                 severity: .high),
        Loophole(id: "git-config-worktree", group: .git, title: loc("config.worktree files"),
                 risk: loc("When extensions.worktreeConfig is on, git also reads config.worktree, which can hold core.hooksPath or core.fsmonitor."),
                 handling: .removed, handlingDetail: loc("Every config.worktree is deleted, and the setting that enables them is dropped by the rebuild."),
                 severity: .high),
        Loophole(id: "git-config-include", group: .git, title: loc("Config files pulled in with include.path"),
                 risk: loc("include.path and includeIf load more settings from another file, which can contain any of the commands above."),
                 handling: .removed, handlingDetail: loc("The include line is dropped by the rebuild and included files inside the archive are deleted."),
                 severity: .high),
        Loophole(id: "git-alternates", group: .git, title: loc("Object alternates"),
                 risk: loc("objects/info/alternates makes git read objects from another folder, which can make history look different from what is in the archive."),
                 handling: .removed, handlingDetail: loc("The alternates files are deleted."),
                 severity: .caution),
        Loophole(id: "git-sequencer-state", group: .git, title: loc("Interrupted rebase, cherry-pick or revert"),
                 risk: loc("A repository can arrive half-way through an interactive rebase. git status then tells you to run git rebase --continue, which carries out the saved to-do list, and an exec line in it runs any shell command."),
                 handling: .removed, handlingDetail: loc("The saved state (rebase-merge, rebase-apply, sequencer) is deleted, so there is nothing to continue. The to-do list is shown for you to read."),
                 severity: .high),
        Loophole(id: "git-history", group: .git, title: loc("Risky content on other branches, tags or stashes"),
                 risk: loc("A common trick: the branch you are shown is clean, then you are asked to switch to another one (git checkout docs). That branch can bring editor tasks, hook folders, a hidden git repository or an archive onto disk. Files GitStrip removed but git still tracks also come back with git checkout -- ., git stash or git reset --hard."),
                 handling: .warned, handlingDetail: loc("Every branch, tag, stash and the staging area is read (with git, against a private copy of the repository's refs, with none of its settings or hooks) and checked with the same rules, archives included. GitStrip cannot remove what is stored in git's history, so it lists what is where: do not switch to those branches or restore files."),
                 severity: .critical),
        Loophole(id: "git-history-unchecked", group: .git, title: loc("Other branches that could not be checked"),
                 risk: loc("Without git on the Mac, or with a damaged repository, GitStrip cannot read the other branches, tags and stashes."),
                 handling: .warned, handlingDetail: loc("Shown so you know they were not checked. Do not switch branches or restore files in that repository."),
                 severity: .caution),
        Loophole(id: "git-attributes-filter", group: .git, title: loc(".gitattributes filter, diff and merge drivers"),
                 risk: loc(".gitattributes can name filter, diff or merge drivers that run on checkout and diff. They only run if the config defines them."),
                 handling: .rebuilt, handlingDetail: loc("Neutralised by the config rebuild, which drops every driver definition. .gitattributes itself is left alone."),
                 severity: .info),
        Loophole(id: "project-hook-folder", group: .git, title: loc("Hook folders kept in the project (.husky, .githooks…)"),
                 risk: loc("Files here become live hooks as soon as something sets core.hooksPath to the folder — husky does this on npm install, and so can a malicious install script. They may also arrive on another branch."),
                 handling: .removed, handlingDetail: loc("The hook files are deleted."),
                 severity: .caution),
        Loophole(id: "hook-manager-config", group: .git, title: loc("Hook manager configuration"),
                 risk: loc("pre-commit, lefthook and simple-git-hooks install and run git hooks from their config file once set up."),
                 handling: .removed, handlingDetail: loc("The config file is deleted."),
                 severity: .caution),
        Loophole(id: "gitmodules-url", group: .git, title: loc("Suspicious submodule URLs in .gitmodules"),
                 risk: loc("Submodule URLs using ext:: or starting with a dash have been used for command execution in older git versions."),
                 handling: .warned, handlingDetail: loc("Shown for you to read. Keep git up to date and do not run git submodule update on an untrusted project."),
                 severity: .high),

        // MARK: Archives
        Loophole(id: "nested-archive", group: .archive, title: loc("Archives inside the archive"),
                 risk: loc("A hooked repository can be hidden in a zip inside a tar inside a 7z, or in a file renamed to look like data."),
                 handling: .removed, handlingDetail: loc("Archives are found by extension and by file signature, opened up to 6 levels deep, cleaned and repacked in place."),
                 severity: .high),
        Loophole(id: "nested-archive-unreadable", group: .archive, title: loc("Nested archives that cannot be opened"),
                 risk: loc("A password-protected or damaged archive cannot be checked and could contain anything."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "archive-path-traversal", group: .archive, title: loc("Entries that write outside the extraction folder"),
                 risk: loc("Entries named ../something or /absolute/path try to write files outside the folder you extract to."),
                 handling: .refused, handlingDetail: loc("bsdtar refuses these entries and GitStrip refuses the archive."),
                 severity: .critical),
        Loophole(id: "archive-differential", group: .archive, title: loc("Zip that unpacks differently in different tools"),
                 risk: loc("A zip names each file twice: in the central directory at the end and in a local header before the file's data. A crafted zip can name a harmless file in one place and .git/hooks/post-checkout in the other, so unzip shows one thing while Finder or a streaming tool writes a live hook."),
                 handling: .warned, handlingDetail: loc("GitStrip reads both lists itself and with libarchive, and warns if they differ. It extracts and checks the local-header names (what Finder's Archive Utility writes), so hidden hooks are found and removed. The cleaned copy is consistent; never extract the original with another tool."),
                 severity: .critical),
        Loophole(id: "archive-name-collision", group: .archive, title: loc("Duplicate or case-colliding names"),
                 risk: loc("Two entries with the same name, or names that differ only in upper/lower case, overwrite each other on a Mac. Which one wins depends on the tool."),
                 handling: .warned, handlingDetail: loc("GitStrip compares names the way macOS does (ignoring case and Unicode form) and warns. The cleaned copy contains only the files GitStrip extracted and checked."),
                 severity: .high),
        Loophole(id: "archive-unreadable", group: .archive, title: loc("Archives built to break scanners"),
                 risk: loc("An archive that a scanner's extractor rejects (sizes that lie, damaged headers, odd encodings) can still open in Archive Utility or unzip. If the scanner just gives up, the person opens it another way and the hooks are back."),
                 handling: .warned, handlingDetail: loc("Treated as suspicious, not as a simple error. Automatic checks move it to the holding area; an archive you open yourself gets a Move to Holding Area button and a warning not to extract it another way. Archives that are merely too large are left alone."),
                 severity: .high),
        Loophole(id: "archive-formats", group: .archive, title: loc("Less common archive formats"),
                 risk: loc("Archive Utility and other tools open zstd, lz4, lzip, cpio, xar, cab, ISO, ar and Java/Python/VS Code package formats. A hooked repository in one of these is just as live once extracted."),
                 handling: .removed, handlingDetail: loc("GitStrip opens every format the system's libarchive reads, found by name or by signature. A nested file in a format it cannot read is removed as an opaque binary; a top-level one is refused."),
                 severity: .high),
        Loophole(id: "browser-auto-extract", group: .archive, title: loc("Browsers that unpack downloads by themselves"),
                 risk: loc("Safari's \"Open 'safe' files after downloading\" unpacks zips straight into Downloads, so the hooked folder is on disk before anyone looks at it."),
                 handling: .warned, handlingDetail: loc("With automatic checks on, GitStrip also checks new folders in Downloads that look like projects and moves malicious ones to the holding area. Turning the Safari setting off is still safer."),
                 severity: .high),
        Loophole(id: "archive-size", group: .archive, title: loc("Archive bombs"),
                 risk: loc("A small archive can expand to enormous sizes or millions of files to fill the disk or hang tools."),
                 handling: .refused, handlingDetail: loc("Archives declaring more than 8 GB or 250,000 entries are refused (sizes are as declared by the archive). Automatic checks open up to 2 GB; a bigger download that expands more than 100 times its size, as filler does, is moved to the holding area like an archive that cannot be opened, and one you open yourself can be moved there with a click."),
                 severity: .high),

        // MARK: Tooling
        Loophole(id: "vscode", group: .tooling, title: loc("VS Code workspace settings (.vscode, *.code-workspace)"),
                 risk: loc("Tasks can run when the folder opens; settings can point VS Code at a different git, shell or interpreter; mcp.json can start programs. None of this is needed to read code."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "jetbrains", group: .tooling, title: loc("JetBrains project settings (.idea)"),
                 risk: loc("Run configurations, startup tasks and external tools can run programs when the project is opened or built."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "other-editors", group: .tooling, title: loc("Other editor project settings"),
                 risk: loc("Fleet, Zed, Nova, Helix and Sublime project files can define tasks and tool paths, and Neovim (.nvim.lua, .exrc, .lazy.lua) and Emacs (.dir-locals.el) run project files as code once trusted."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "devcontainer", group: .tooling, title: loc("Dev container definitions"),
                 risk: loc("postCreateCommand and similar run commands, and can mount your files, when an editor offers to reopen the project in a container."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "ai-assistant", group: .tooling, title: loc("AI coding assistant configuration"),
                 risk: loc("Claude Code, Cursor, Windsurf, Continue, Gemini, Codex and GitHub Copilot settings can define hooks and MCP servers that run commands (Copilot's are in .github/hooks), OpenHands runs .openhands/setup.sh whenever it starts work on the project, Amp, Mistral Vibe and Tabnine read MCP servers from .amp, .vibe and .tabnine, Pi runs TypeScript extensions from .pi/extensions once the project is trusted, and instruction files, workflows and skills (.github/instructions, .github/skills, .agents, and Antigravity's .agent) can carry prompt injection or commands the assistant runs without asking."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "shell-env", group: .tooling, title: loc("Directory environment tools (.envrc, mise)"),
                 risk: loc("direnv, mise and zsh-autoenv run shell code when you cd into the folder (once allowed). mise reads mise.toml, mise.<environment>.toml, .config/mise.toml and mise/config.toml. R runs .Rprofile (or the file .Renviron names) when it starts in the folder, which RStudio and Positron do as soon as the project opens, without asking."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "package-manager-config", group: .tooling, title: loc("Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)"),
                 risk: loc("yarnPath runs a JavaScript file on every yarn command; .pnpmfile.cjs runs on install; .npmrc can change the shell used for scripts or the registry packages come from; a mirror in .bundle/config makes bundle install fetch every gem from another server while the Gemfile and Gemfile.lock still name rubygems.org."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy, along with bundled yarn releases."),
                 severity: .high),
        Loophole(id: "node-modules", group: .tooling, title: loc("Bundled node_modules"),
                 risk: loc("Prebuilt dependencies can contain anything, and are run by npm start, tests and editors. A real project never needs to ship them."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy. npm install recreates it from the registry."),
                 severity: .high),
        Loophole(id: "build-output", group: .tooling, title: loc("Generated build output (.output, .nuxt, .next, .svelte-kit…)"),
                 risk: loc("Folders a framework's build writes, holding bundled code that npm start, npm run preview or a deploy script runs. Bundled code always looks like malware to a pattern check (it talks to the network, reads the environment and runs generated code), so a payload could hide in it. A project you are sent to review never needs it."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy; building the project recreates it. Its code is still read: files with red-flag patterns are listed on this one item, and an install script that runs code from it makes it high risk."),
                 severity: .high),
        Loophole(id: "python-venv", group: .tooling, title: loc("Bundled Python environments (.venv, venv, conda)"),
                 risk: loc("A virtual environment holds installed packages, and a small .pth file inside it runs Python code every time that environment's Python starts. VS Code's Python extension finds a .venv in the folder and starts it to read its version — just from opening the folder. A real project never needs to ship one."),
                 handling: .removed, handlingDetail: loc("Found by name (.venv, venv) and by contents (pyvenv.cfg, conda-meta), and deleted from the cleaned copy. pip install recreates it. The .pth files it held are shown in the report."),
                 severity: .high),
        Loophole(id: "cargo-config", group: .tooling, title: loc("Cargo settings (.cargo)"),
                 risk: loc(".cargo/config.toml can name a wrapper program that Cargo runs instead of the compiler, or a runner for every cargo run and cargo test. VS Code's Rust extension runs cargo check by itself when the folder opens."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy. Building without it uses Cargo's normal settings."),
                 severity: .high),
        Loophole(id: "gradle-wrapper-url", group: .tooling, title: loc("Gradle wrapper downloading Gradle from elsewhere"),
                 risk: loc("gradle/wrapper/gradle-wrapper.properties says where to download Gradle itself. IntelliJ and Android Studio fetch and run it when they import the project, and so does ./gradlew. Pointed at the attacker's server, the whole build tool is theirs."),
                 handling: .removed, handlingDetail: loc("A wrapper whose distributionUrl is not https://services.gradle.org/distributions/ is deleted from the cleaned copy; the IDE then uses a Gradle it trusts."),
                 severity: .critical),
        Loophole(id: "maven-config", group: .tooling, title: loc("Maven settings that load code (.mvn)"),
                 risk: loc(".mvn/wrapper/maven-wrapper.properties says where to download Maven itself, and .mvn/jvm.config and maven.config add options to every Maven run — including Java agents, which run any code. IntelliJ reads them when it imports the project, and so does ./mvnw."),
                 handling: .removed, handlingDetail: loc("A wrapper that downloads Maven from anywhere but https://repo.maven.apache.org/maven2/, and a jvm.config or maven.config that adds Java agents, extension class paths or settings files, are deleted from the cleaned copy."),
                 severity: .critical),
        Loophole(id: "toolchain-source", group: .tooling, title: loc("Compilers and runtimes taken from the project or another server"),
                 risk: loc("Version files can say where a toolchain comes from, not just which version: rust-toolchain.toml with path, .tool-versions with path: (asdf and mise), global.json with sdk paths (.NET), .bazeliskrc with another download address, gradle/gradle-daemon-jvm.properties with toolchainUrl, gradle.properties with org.gradle.java.home in the project or a Java agent in org.gradle.jvmargs, uv.toml with python-downloads-json-url, .bazelversion naming a fork (a Bazel release anyone can publish on GitHub), and .jvmopts or .sbtopts loading a Java agent into sbt. The editor or the first cargo, node, dotnet, bazel, Gradle, sbt or uv command then runs that program instead of the real one, or loads the agent into it."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy when it names a folder, a download address or a Java agent; the tool then uses a toolchain you installed. Plain version numbers and memory settings are left alone."),
                 severity: .high),
        Loophole(id: "editor-auto-build", group: .tooling, title: loc("Projects that editors build as soon as they are opened"),
                 risk: loc("Opening a Rust project in VS Code runs its build.rs and code-generating macros (the Rust extension checks the project by itself), and opening a Gradle project in IntelliJ or Android Studio runs its build scripts. VS Code's Ruby LSP runs bundle install (the Gemfile is Ruby code), ElixirLS compiles mix.exs, C# Dev Kit, Rider and Visual Studio run MSBuild targets from .csproj and Directory.Build files, and Xcode runs an app's Run Script build phases when it builds a SwiftUI preview. That is the project's own code, running before you have chosen to run anything — even with .vscode and .idea removed."),
                 handling: .warned, handlingDetail: loc("Shown with the build code, for you to read. Not changed, because it is part of the project. When the editor asks whether you trust the folder, choose Restricted Mode (VS Code) or Preview in Safe Mode (IntelliJ) until you have read it."),
                 severity: .high),
        Loophole(id: "linter-plugins", group: .tooling, title: loc("Linter and analyser settings that load code"),
                 risk: loc("Editors run linters by themselves as soon as a file is opened in a trusted folder, with the project's settings: VS Code's Pylint, Mypy and Flake8 extensions for Python, and the Dart analysis server for Dart and Flutter. pylint's init-hook is Python code it runs on start-up, load-plugins and mypy's plugins can import a module from the project, flake8 loads [flake8:local-plugins], and analysis_options.yaml can run an analyzer plugin from a folder or git repository."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy when the linter's own file (.pylintrc, mypy.ini, .flake8, analysis_options.yaml) loads code; shown, not changed, when the setting is in pyproject.toml, setup.cfg or tox.ini, which hold the project's other settings. An init-hook that only adds folders to sys.path, and plugins installed as packages, are left alone."),
                 severity: .high),
        Loophole(id: "npm-lifecycle", group: .tooling, title: loc("npm install scripts"),
                 risk: loc("preinstall, install, postinstall and prepare run automatically on npm, yarn or pnpm install."),
                 handling: .warned, handlingDetail: loc("Shown with the script files they run. Not changed, because package.json is part of the project."),
                 severity: .caution),
        Loophole(id: "dependency-source", group: .tooling, title: loc("Dependencies downloaded from outside the public registries"),
                 risk: loc("package.json can name a dependency by a download address, and a lock file (package-lock.json, npm-shrinkwrap.json, yarn.lock, pnpm-lock.yaml, bun.lock, uv.lock) says where every package is downloaded from; requirements.txt, pyproject.toml, uv.toml and Pipfile can switch to another index or name a package by address, NuGet.Config can replace nuget.org, Cargo.toml and Cargo.lock can take crates from a git repository or another registry, and composer.json and composer.lock can take packages from another server. npm install, uv run, pip install, pipenv install, composer install, a .NET restore (which C# Dev Kit and Rider run when the project opens) or VS Code's Rust extension opening the folder (which also runs the crates' build scripts) fetches from there, so a familiar package name can be swapped for a package from anywhere, install script included, without the dependency list showing it."),
                 handling: .warned, handlingDetail: loc("Addresses that are not the public npm registry, PyPI, nuget.org, crates.io or Packagist (and the code hosts Packagist uses) are listed, with their lines. Not changed, because the file is part of the project; delete the lock file before installing if you have not checked them."),
                 severity: .high),
        Loophole(id: "composer-scripts", group: .tooling, title: loc("Composer install scripts"),
                 risk: loc("composer install runs the post-install-cmd, pre- and post-autoload-dump and package event scripts in composer.json, and composer update and composer require run the update scripts. Laravel's default scripts run php artisan, which starts the project's own code. allow-plugins can approve Composer plugins in advance, which then run on every Composer command."),
                 handling: .warned, handlingDetail: loc("Shown with the commands they run. Not changed, because composer.json is part of the project. Install with composer install --no-scripts --no-plugins until you have read it."),
                 severity: .caution),

        // MARK: Files that hide code
        Loophole(id: "disguised-file", group: .content, title: loc("Files whose contents do not match their name"),
                 risk: loc("A \"logo.png\" or \"data.json\" that is really a program, script or archive. Project code can load and run it while it looks like an asset."),
                 handling: .removed, handlingDetail: loc("Found by comparing the file signature with the extension. Deleted from the cleaned copy."),
                 severity: .critical),
        Loophole(id: "embedded-executable", group: .content, title: loc("Compiled programs in the project"),
                 risk: loc("Mach-O, ELF or Windows programs inside a source project are rarely needed for a review and can be run by scripts or the app."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "image-appended-data", group: .content, title: loc("Data hidden after the end of an image"),
                 risk: loc("Extra bytes after a PNG's IEND, a JPEG's end marker or a GIF's trailer are invisible in image viewers. Malware uses them to carry a second stage that project code extracts and runs."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy. The hidden data is shown (as readable strings) in the report."),
                 severity: .high),
        Loophole(id: "svg-script", group: .content, title: loc("SVG images with scripts"),
                 risk: loc("SVG is XML and can contain <script>, event handlers and javascript: links that run when the image is opened in a browser or served by the app."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "pdf-active-content", group: .content, title: loc("PDFs with JavaScript, auto-actions or embedded files"),
                 risk: loc("/JavaScript, /OpenAction, /AA, /Launch, /EmbeddedFile, /RichMedia and /XFA let a PDF run script, open programs or carry hidden files."),
                 handling: .removed, handlingDetail: loc("GitStrip reads the raw PDF (it never renders it), decodes #-escaped names and inflates compressed streams to find these. Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "office-macros", group: .content, title: loc("Office documents with macros"),
                 risk: loc("Word, Excel and PowerPoint macros (vbaProject.bin, .docm/.xlsm/.pptm, VBA in old .doc/.xls files) run code when enabled."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "macos-runnable", group: .content, title: loc("Double-clickable programs and scripts"),
                 risk: loc(".command, .tool, .app, .pkg, .dmg, AppleScript, .terminal and location files on a Mac (and .exe, .bat, .ps1, .vbs, .lnk on Windows) run or open programs when double-clicked."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "encoded-payload", group: .content, title: loc("Encoded payloads in text files"),
                 risk: loc("A long base64 or hex string (sometimes reversed) in a JSON, CSS, Markdown or other text file that decodes to a program, archive, script or code. Project code decodes and runs it."),
                 handling: .removed, handlingDetail: loc("Every text file is checked: long encoded strings are decoded forwards and backwards and inspected. Data files containing one are deleted; source files are flagged (see suspicious source)."),
                 severity: .critical),
        Loophole(id: "hidden-unicode", group: .content, title: loc("Direction-changing characters in text files"),
                 risk: loc("Bidirectional control characters make text display in a different order from how programs read it (\"Trojan Source\")."),
                 handling: .removed, handlingDetail: loc("Data files containing them are deleted; source files are flagged. Every character is shown as ⟦U+XXXX⟧ in the viewer."),
                 severity: .high),
        Loophole(id: "opaque-binary", group: .content, title: loc("Binary files GitStrip cannot recognise"),
                 risk: loc("Anything that is not text and not a known format (images, fonts, audio, video, PDF, Office, archives) could hold encrypted or custom-packed payloads."),
                 handling: .removed, handlingDetail: loc("Default-deny: unrecognised binary files are deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "symlink-outside", group: .content, title: loc("Links that point outside the project"),
                 risk: loc("A project file that is really a link to ~/.ssh/id_rsa, ~/.aws/credentials or a browser profile makes the project's own code read your secrets when it loads its \"config\" — and a link can redirect where files are written."),
                 handling: .removed, handlingDetail: loc("Every symbolic link whose target is outside the project (absolute paths, ~ or ../ escapes) is deleted."),
                 severity: .critical),
        Loophole(id: "deceptive-filename", group: .content, title: loc("Deceptive file names"),
                 risk: loc("Names with direction-changing or control characters, or long runs of spaces, can make \"photo‮gpj.app\" look like \"photoppa.jpg\" or hide the real extension."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy."),
                 severity: .high),
        Loophole(id: "exec-permissions", group: .content, title: loc("Executable permissions"),
                 risk: loc("An executable bit lets a file run with ./name — and an extensionless #! script opens in Terminal and runs when double-clicked. Copies made by tools often lose the download flag that makes macOS ask first."),
                 handling: .removed, handlingDetail: loc("Executable permission is removed from every file in the cleaned copy, #! scripts included, and the cleaned archive is flagged as downloaded so macOS still asks before opening what is extracted from it. Run chmod +x yourself on a script you have read."),
                 severity: .caution),
        Loophole(id: "special-files", group: .content, title: loc("Pipes, sockets and device files"),
                 risk: loc("A tar can carry named pipes and similar special files. Reading one blocks forever, which can hang scanners and editors, and source code never needs them."),
                 handling: .removed, handlingDetail: loc("Never opened by GitStrip, and deleted from the cleaned copy."),
                 severity: .caution),
        Loophole(id: "macos-metadata", group: .content, title: loc("macOS metadata files (__MACOSX, ._*)"),
                 risk: loc("AppleDouble files carry extended attributes and resource forks that some tools restore — a place to tuck data out of sight."),
                 handling: .removed, handlingDetail: loc("Deleted from the cleaned copy; extraction never applies them."),
                 severity: .info),
        Loophole(id: "suspicious-source", group: .content, title: loc("Source code with high-confidence red flags"),
                 risk: loc("Project code that decodes and runs hidden payloads, pipes downloads into a shell, references wallet extensions or credential files, or contains invisible characters."),
                 handling: .warned, handlingDetail: loc("Only critical patterns are reported, to avoid noise. Not changed — read the flagged lines before running anything."),
                 severity: .critical),

        // MARK: Residual
        Loophole(id: "residual-project-code", group: .residual, title: loc("Malware in the project's own code"),
                 risk: loc("Fake interview tasks often hide the payload in the application itself — server start-up code, tests or build scripts — so it runs when you run the project."),
                 handling: .notCovered, handlingDetail: loc("Read the code before running it, and run it only with “Try It in a Sandbox”: a Linux container that sees a copy of the project and nothing of your Mac."),
                 severity: .critical),
        Loophole(id: "residual-dependencies", group: .residual, title: loc("Malicious dependencies"),
                 risk: loc("npm install can fetch typosquatted or compromised packages named in package.json."),
                 handling: .notCovered, handlingDetail: loc("Check unfamiliar dependencies, and run npm install only inside GitStrip's sandbox (or with --ignore-scripts)."),
                 severity: .high),
        Loophole(id: "residual-original-archive", group: .residual, title: loc("Using the original archive"),
                 risk: loc("Only the cleaned copy is safe. Extracting the original with any tool brings everything back."),
                 handling: .notCovered, handlingDetail: loc("Delete the original after cleaning, or keep it zipped as evidence."),
                 severity: .high),
        Loophole(id: "residual-kept", group: .residual, title: loc("Items you chose to keep"),
                 risk: loc("Anything you keep stays in the cleaned copy and can run."),
                 handling: .notCovered, handlingDetail: loc("Listed on the result screen."),
                 severity: .high),
        Loophole(id: "residual-git-version", group: .residual, title: loc("Bugs in git itself"),
                 risk: loc("Old git versions have had bugs that let a malicious repository run code on clone or checkout (for example CVE-2024-32002)."),
                 handling: .notCovered, handlingDetail: loc("Keep git up to date."),
                 severity: .high),
        Loophole(id: "residual-heuristics", group: .residual, title: loc("Risk ratings are pattern matches"),
                 risk: loc("A low rating does not mean safe: patterns can be evaded. Removal does not depend on the rating."),
                 handling: .notCovered, handlingDetail: loc("Everything listed is removed by default, whatever its rating."),
                 severity: .info),
        Loophole(id: "residual-viewer-exploits", group: .residual, title: loc("Exploits in image and PDF viewers"),
                 risk: loc("A crafted image, font or PDF can attack a bug in the program that opens it. GitStrip never renders the files it checks, but your viewer will."),
                 handling: .notCovered, handlingDetail: loc("Keep macOS and your apps up to date; avoid opening documents that came with an untrusted project."),
                 severity: .caution),
        Loophole(id: "residual-disk-images", group: .residual, title: loc("Disk images and installers"),
                 risk: loc(".dmg disk images and .pkg installers can contain anything, and installers run scripts as administrator."),
                 handling: .notCovered, handlingDetail: loc("Removed when found inside an archive; a top-level one is refused. Do not open disk images or installers from a job contact."),
                 severity: .high),
        Loophole(id: "residual-race", group: .residual, title: loc("Running something before the check finishes"),
                 risk: loc("Automatic checks start once a download has finished. Anything opened or extracted with another tool before GitStrip has moved the file can already have run."),
                 handling: .notCovered, handlingDetail: loc("Wait for GitStrip's notification before touching a new download."),
                 severity: .caution),
        Loophole(id: "residual-other-runners", group: .residual, title: loc("Things you run yourself"),
                 risk: loc("Makefiles, docker-compose files, shell scripts and README instructions run whatever they contain when you run them."),
                 handling: .notCovered, handlingDetail: loc("Read before you run."),
                 severity: .caution),
    ]
}
