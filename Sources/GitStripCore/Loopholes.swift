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
}

public enum LoopholeGroup: String, Sendable, CaseIterable {
    case git = "Git"
    case archive = "Archives"
    case tooling = "Editors, AI assistants and tools"
    case content = "Files that hide code"
    case residual = "Residual risks"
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

    private static let byID: [String: Loophole] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func group(_ group: LoopholeGroup) -> [Loophole] { all.filter { $0.group == group } }

    public static let all: [Loophole] = [
        // MARK: Git
        Loophole(id: "git-hook", group: .git, title: "Hook files in a git folder",
                 risk: "Git runs files in .git/hooks automatically on commit, checkout, merge, push and more, as you, without asking. Git never copies hooks when cloning, so a hook inside a download was put there on purpose.",
                 handling: .removed, handlingDetail: "Every file in every hooks folder is deleted (including .sample files and hidden helpers), leaving an empty hooks folder — the same as a repository with no hooks.",
                 severity: .caution),
        Loophole(id: "git-hooks-symlink", group: .git, title: "Hooks folder or hook file is a symbolic link",
                 risk: "If .git/hooks is a link to an ordinary project folder (for example docs/img), git runs whatever is in that folder, while .git/hooks looks empty to anyone who only lists it.",
                 handling: .removed, handlingDetail: "The link is deleted and replaced with an empty, real hooks folder.",
                 severity: .critical),
        Loophole(id: "git-symlink", group: .git, title: "Other symbolic links inside a git folder",
                 risk: "Git does not create links inside .git. A linked config, HEAD or objects folder can make git read settings or files from elsewhere.",
                 handling: .removed, handlingDetail: "Every symbolic link inside a git folder is deleted. A deleted config is re-created from the safe list.",
                 severity: .high),
        Loophole(id: "git-folder-symlink", group: .git, title: ".git is a symbolic link",
                 risk: "A project whose .git is a link uses whatever git folder the link points at — including its hooks and config.",
                 handling: .removed, handlingDetail: "The link is deleted, so git no longer treats the folder as a repository.",
                 severity: .high),
        Loophole(id: "git-link-outside", group: .git, title: ".git file or commondir pointing outside the archive",
                 risk: "Worktrees and submodules use a small file (gitdir: … or commondir) to point at their git folder. If that is outside the archive, its hooks cannot be checked.",
                 handling: .removed, handlingDetail: "The pointer file is deleted.",
                 severity: .high),
        Loophole(id: "git-config", group: .git, title: "Repository config settings that run commands",
                 risk: "Many git settings run programs: core.hooksPath, core.fsmonitor, core.sshCommand, core.pager, core.editor, credential.helper, filter drivers, diff and merge drivers, shell aliases, gpg.program, include.path and more — and core.worktree can point checkout at a folder outside the project (for example your home folder, to drop a new ~/.zshrc). New ones appear in new git versions.",
                 handling: .rebuilt, handlingDetail: "Every repository config is rewritten from a short safe list (repository format, remotes, branches, submodule URLs and a few core switches). Anything not on the list is dropped, so settings GitStrip has never heard of are removed too. Unsafe remote URLs (ext::, option injection) are dropped.",
                 severity: .high),
        Loophole(id: "git-config-formatting", group: .git, title: "Config written in an unusual way",
                 risk: "Git accepts settings on the same line as their [section] header, values continued across lines with a backslash, and a byte-order mark. Simple scanners miss settings written like this.",
                 handling: .rebuilt, handlingDetail: "GitStrip's parser follows git's rules for these forms, and the rebuilt config is written in plain one-setting-per-line form.",
                 severity: .high),
        Loophole(id: "git-config-worktree", group: .git, title: "config.worktree files",
                 risk: "When extensions.worktreeConfig is on, git also reads config.worktree, which can hold core.hooksPath or core.fsmonitor.",
                 handling: .removed, handlingDetail: "Every config.worktree is deleted, and the setting that enables them is dropped by the rebuild.",
                 severity: .high),
        Loophole(id: "git-config-include", group: .git, title: "Config files pulled in with include.path",
                 risk: "include.path and includeIf load more settings from another file, which can contain any of the commands above.",
                 handling: .removed, handlingDetail: "The include line is dropped by the rebuild and included files inside the archive are deleted.",
                 severity: .high),
        Loophole(id: "git-alternates", group: .git, title: "Object alternates",
                 risk: "objects/info/alternates makes git read objects from another folder, which can make history look different from what is in the archive.",
                 handling: .removed, handlingDetail: "The alternates files are deleted.",
                 severity: .caution),
        Loophole(id: "git-sequencer-state", group: .git, title: "Interrupted rebase, cherry-pick or revert",
                 risk: "A repository can arrive half-way through an interactive rebase. git status then tells you to run git rebase --continue, which carries out the saved to-do list, and an exec line in it runs any shell command.",
                 handling: .removed, handlingDetail: "The saved state (rebase-merge, rebase-apply, sequencer) is deleted, so there is nothing to continue. The to-do list is shown for you to read.",
                 severity: .high),
        Loophole(id: "git-attributes-filter", group: .git, title: ".gitattributes filter, diff and merge drivers",
                 risk: ".gitattributes can name filter, diff or merge drivers that run on checkout and diff. They only run if the config defines them.",
                 handling: .rebuilt, handlingDetail: "Neutralised by the config rebuild, which drops every driver definition. .gitattributes itself is left alone.",
                 severity: .info),
        Loophole(id: "project-hook-folder", group: .git, title: "Hook folders kept in the project (.husky, .githooks…)",
                 risk: "Files here become live hooks as soon as something sets core.hooksPath to the folder — husky does this on npm install, and so can a malicious install script. They may also arrive on another branch.",
                 handling: .removed, handlingDetail: "The hook files are deleted.",
                 severity: .caution),
        Loophole(id: "hook-manager-config", group: .git, title: "Hook manager configuration",
                 risk: "pre-commit, lefthook and simple-git-hooks install and run git hooks from their config file once set up.",
                 handling: .removed, handlingDetail: "The config file is deleted.",
                 severity: .caution),
        Loophole(id: "gitmodules-url", group: .git, title: "Suspicious submodule URLs in .gitmodules",
                 risk: "Submodule URLs using ext:: or starting with a dash have been used for command execution in older git versions.",
                 handling: .warned, handlingDetail: "Shown for you to read. Keep git up to date and do not run git submodule update on an untrusted project.",
                 severity: .high),

        // MARK: Archives
        Loophole(id: "nested-archive", group: .archive, title: "Archives inside the archive",
                 risk: "A hooked repository can be hidden in a zip inside a tar inside a 7z, or in a file renamed to look like data.",
                 handling: .removed, handlingDetail: "Archives are found by extension and by file signature, opened up to 6 levels deep, cleaned and repacked in place.",
                 severity: .high),
        Loophole(id: "nested-archive-unreadable", group: .archive, title: "Nested archives that cannot be opened",
                 risk: "A password-protected or damaged archive cannot be checked and could contain anything.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "archive-path-traversal", group: .archive, title: "Entries that write outside the extraction folder",
                 risk: "Entries named ../something or /absolute/path try to write files outside the folder you extract to.",
                 handling: .refused, handlingDetail: "bsdtar refuses these entries and GitStrip refuses the archive.",
                 severity: .critical),
        Loophole(id: "archive-differential", group: .archive, title: "Zip that unpacks differently in different tools",
                 risk: "A zip names each file twice: in the central directory at the end and in a local header before the file's data. A crafted zip can name a harmless file in one place and .git/hooks/post-checkout in the other, so unzip shows one thing while Finder or a streaming tool writes a live hook.",
                 handling: .warned, handlingDetail: "GitStrip reads both lists itself and with libarchive, and warns if they differ. It extracts and checks the local-header names (what Finder's Archive Utility writes), so hidden hooks are found and removed. The cleaned copy is consistent; never extract the original with another tool.",
                 severity: .critical),
        Loophole(id: "archive-name-collision", group: .archive, title: "Duplicate or case-colliding names",
                 risk: "Two entries with the same name, or names that differ only in upper/lower case, overwrite each other on a Mac. Which one wins depends on the tool.",
                 handling: .warned, handlingDetail: "GitStrip compares names the way macOS does (ignoring case and Unicode form) and warns. The cleaned copy contains only the files GitStrip extracted and checked.",
                 severity: .high),
        Loophole(id: "archive-unreadable", group: .archive, title: "Archives built to break scanners",
                 risk: "An archive that a scanner's extractor rejects (sizes that lie, damaged headers, odd encodings) can still open in Archive Utility or unzip. If the scanner just gives up, the person opens it another way and the hooks are back.",
                 handling: .warned, handlingDetail: "Treated as suspicious, not as a simple error. Automatic checks move it to the holding area; an archive you open yourself gets a Move to Holding Area button and a warning not to extract it another way. Archives that are merely too large are left alone.",
                 severity: .high),
        Loophole(id: "archive-formats", group: .archive, title: "Less common archive formats",
                 risk: "Archive Utility and other tools open zstd, lz4, lzip, cpio, xar, cab, ISO, ar and Java/Python/VS Code package formats. A hooked repository in one of these is just as live once extracted.",
                 handling: .removed, handlingDetail: "GitStrip opens every format the system's libarchive reads, found by name or by signature. A nested file in a format it cannot read is removed as an opaque binary; a top-level one is refused.",
                 severity: .high),
        Loophole(id: "browser-auto-extract", group: .archive, title: "Browsers that unpack downloads by themselves",
                 risk: "Safari's \"Open 'safe' files after downloading\" unpacks zips straight into Downloads, so the hooked folder is on disk before anyone looks at it.",
                 handling: .warned, handlingDetail: "With automatic checks on, GitStrip also checks new folders in Downloads that look like projects and moves malicious ones to the holding area. Turning the Safari setting off is still safer.",
                 severity: .high),
        Loophole(id: "archive-size", group: .archive, title: "Archive bombs",
                 risk: "A small archive can expand to enormous sizes or millions of files to fill the disk or hang tools.",
                 handling: .refused, handlingDetail: "Archives declaring more than 8 GB or 250,000 entries are refused (sizes are as declared by the archive).",
                 severity: .high),

        // MARK: Tooling
        Loophole(id: "vscode", group: .tooling, title: "VS Code workspace settings (.vscode, *.code-workspace)",
                 risk: "Tasks can run when the folder opens; settings can point VS Code at a different git, shell or interpreter; mcp.json can start programs. None of this is needed to read code.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "jetbrains", group: .tooling, title: "JetBrains project settings (.idea)",
                 risk: "Run configurations, startup tasks and external tools can run programs when the project is opened or built.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "other-editors", group: .tooling, title: "Other editor project settings",
                 risk: "Fleet, Zed, Nova and Sublime project files can define tasks and tool paths.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "devcontainer", group: .tooling, title: "Dev container definitions",
                 risk: "postCreateCommand and similar run commands, and can mount your files, when an editor offers to reopen the project in a container.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "ai-assistant", group: .tooling, title: "AI coding assistant configuration",
                 risk: "Claude Code, Cursor, Windsurf, Continue, Gemini and Codex settings can define hooks and MCP servers that run commands, and instruction files can carry prompt injection.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "shell-env", group: .tooling, title: "Directory environment tools (.envrc, mise)",
                 risk: "direnv and mise run shell code when you cd into the folder (once allowed).",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "package-manager-config", group: .tooling, title: "Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs)",
                 risk: "yarnPath runs a JavaScript file on every yarn command; .pnpmfile.cjs runs on install; .npmrc can change the shell used for scripts or the registry packages come from.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy, along with bundled yarn releases.",
                 severity: .high),
        Loophole(id: "node-modules", group: .tooling, title: "Bundled node_modules",
                 risk: "Prebuilt dependencies can contain anything, and are run by npm start, tests and editors. A real project never needs to ship them.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy. npm install recreates it from the registry.",
                 severity: .high),
        Loophole(id: "python-venv", group: .tooling, title: "Bundled Python environments (.venv, venv, conda)",
                 risk: "A virtual environment holds installed packages, and a small .pth file inside it runs Python code every time that environment's Python starts. VS Code's Python extension finds a .venv in the folder and starts it to read its version — just from opening the folder. A real project never needs to ship one.",
                 handling: .removed, handlingDetail: "Found by name (.venv, venv) and by contents (pyvenv.cfg, conda-meta), and deleted from the cleaned copy. pip install recreates it. The .pth files it held are shown in the report.",
                 severity: .high),
        Loophole(id: "cargo-config", group: .tooling, title: "Cargo settings (.cargo)",
                 risk: ".cargo/config.toml can name a wrapper program that Cargo runs instead of the compiler, or a runner for every cargo run and cargo test. VS Code's Rust extension runs cargo check by itself when the folder opens.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy. Building without it uses Cargo's normal settings.",
                 severity: .high),
        Loophole(id: "gradle-wrapper-url", group: .tooling, title: "Gradle wrapper downloading Gradle from elsewhere",
                 risk: "gradle/wrapper/gradle-wrapper.properties says where to download Gradle itself. IntelliJ and Android Studio fetch and run it when they import the project, and so does ./gradlew. Pointed at the attacker's server, the whole build tool is theirs.",
                 handling: .removed, handlingDetail: "A wrapper whose distributionUrl is not https://services.gradle.org/distributions/ is deleted from the cleaned copy; the IDE then uses a Gradle it trusts.",
                 severity: .critical),
        Loophole(id: "editor-auto-build", group: .tooling, title: "Projects that editors build as soon as they are opened",
                 risk: "Opening a Rust project in VS Code runs its build.rs and code-generating macros (the Rust extension checks the project by itself), and opening a Gradle project in IntelliJ or Android Studio runs its build scripts. That is the project's own code, running before you have chosen to run anything — even with .vscode and .idea removed.",
                 handling: .warned, handlingDetail: "Shown with the build code, for you to read. Not changed, because it is part of the project. When the editor asks whether you trust the folder, choose Restricted Mode (VS Code) or Preview in Safe Mode (IntelliJ) until you have read it.",
                 severity: .high),
        Loophole(id: "npm-lifecycle", group: .tooling, title: "npm install scripts",
                 risk: "preinstall, install, postinstall and prepare run automatically on npm, yarn or pnpm install.",
                 handling: .warned, handlingDetail: "Shown with the script files they run. Not changed, because package.json is part of the project.",
                 severity: .caution),

        // MARK: Files that hide code
        Loophole(id: "disguised-file", group: .content, title: "Files whose contents do not match their name",
                 risk: "A \"logo.png\" or \"data.json\" that is really a program, script or archive. Project code can load and run it while it looks like an asset.",
                 handling: .removed, handlingDetail: "Found by comparing the file signature with the extension. Deleted from the cleaned copy.",
                 severity: .critical),
        Loophole(id: "embedded-executable", group: .content, title: "Compiled programs in the project",
                 risk: "Mach-O, ELF or Windows programs inside a source project are rarely needed for a review and can be run by scripts or the app.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "image-appended-data", group: .content, title: "Data hidden after the end of an image",
                 risk: "Extra bytes after a PNG's IEND, a JPEG's end marker or a GIF's trailer are invisible in image viewers. Malware uses them to carry a second stage that project code extracts and runs.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy. The hidden data is shown (as readable strings) in the report.",
                 severity: .high),
        Loophole(id: "svg-script", group: .content, title: "SVG images with scripts",
                 risk: "SVG is XML and can contain <script>, event handlers and javascript: links that run when the image is opened in a browser or served by the app.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "pdf-active-content", group: .content, title: "PDFs with JavaScript, auto-actions or embedded files",
                 risk: "/JavaScript, /OpenAction, /AA, /Launch, /EmbeddedFile, /RichMedia and /XFA let a PDF run script, open programs or carry hidden files.",
                 handling: .removed, handlingDetail: "GitStrip reads the raw PDF (it never renders it), decodes #-escaped names and inflates compressed streams to find these. Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "office-macros", group: .content, title: "Office documents with macros",
                 risk: "Word, Excel and PowerPoint macros (vbaProject.bin, .docm/.xlsm/.pptm, VBA in old .doc/.xls files) run code when enabled.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "macos-runnable", group: .content, title: "Double-clickable programs and scripts",
                 risk: ".command, .tool, .app, .pkg, .dmg, AppleScript, .terminal and location files on a Mac (and .exe, .bat, .ps1, .vbs, .lnk on Windows) run or open programs when double-clicked.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "encoded-payload", group: .content, title: "Encoded payloads in text files",
                 risk: "A long base64 or hex string (sometimes reversed) in a JSON, CSS, Markdown or other text file that decodes to a program, archive, script or code. Project code decodes and runs it.",
                 handling: .removed, handlingDetail: "Every text file is checked: long encoded strings are decoded forwards and backwards and inspected. Data files containing one are deleted; source files are flagged (see suspicious source).",
                 severity: .critical),
        Loophole(id: "hidden-unicode", group: .content, title: "Direction-changing characters in text files",
                 risk: "Bidirectional control characters make text display in a different order from how programs read it (\"Trojan Source\").",
                 handling: .removed, handlingDetail: "Data files containing them are deleted; source files are flagged. Every character is shown as ⟦U+XXXX⟧ in the viewer.",
                 severity: .high),
        Loophole(id: "opaque-binary", group: .content, title: "Binary files GitStrip cannot recognise",
                 risk: "Anything that is not text and not a known format (images, fonts, audio, video, PDF, Office, archives) could hold encrypted or custom-packed payloads.",
                 handling: .removed, handlingDetail: "Default-deny: unrecognised binary files are deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "symlink-outside", group: .content, title: "Links that point outside the project",
                 risk: "A project file that is really a link to ~/.ssh/id_rsa, ~/.aws/credentials or a browser profile makes the project's own code read your secrets when it loads its \"config\" — and a link can redirect where files are written.",
                 handling: .removed, handlingDetail: "Every symbolic link whose target is outside the project (absolute paths, ~ or ../ escapes) is deleted.",
                 severity: .critical),
        Loophole(id: "deceptive-filename", group: .content, title: "Deceptive file names",
                 risk: "Names with direction-changing or control characters, or long runs of spaces, can make \"photo‮gpj.app\" look like \"photoppa.jpg\" or hide the real extension.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy.",
                 severity: .high),
        Loophole(id: "exec-permissions", group: .content, title: "Executable permissions",
                 risk: "An executable bit lets a file run with ./name — and an extensionless #! script opens in Terminal and runs when double-clicked. Copies made by tools often lose the download flag that makes macOS ask first.",
                 handling: .removed, handlingDetail: "Executable permission is removed from every file in the cleaned copy, #! scripts included, and the cleaned archive is flagged as downloaded so macOS still asks before opening what is extracted from it. Run chmod +x yourself on a script you have read.",
                 severity: .caution),
        Loophole(id: "special-files", group: .content, title: "Pipes, sockets and device files",
                 risk: "A tar can carry named pipes and similar special files. Reading one blocks forever, which can hang scanners and editors, and source code never needs them.",
                 handling: .removed, handlingDetail: "Never opened by GitStrip, and deleted from the cleaned copy.",
                 severity: .caution),
        Loophole(id: "macos-metadata", group: .content, title: "macOS metadata files (__MACOSX, ._*)",
                 risk: "AppleDouble files carry extended attributes and resource forks that some tools restore — a place to tuck data out of sight.",
                 handling: .removed, handlingDetail: "Deleted from the cleaned copy; extraction never applies them.",
                 severity: .info),
        Loophole(id: "suspicious-source", group: .content, title: "Source code with high-confidence red flags",
                 risk: "Project code that decodes and runs hidden payloads, pipes downloads into a shell, references wallet extensions or credential files, or contains invisible characters.",
                 handling: .warned, handlingDetail: "Only critical patterns are reported, to avoid noise. Not changed — read the flagged lines before running anything.",
                 severity: .critical),

        // MARK: Residual
        Loophole(id: "residual-project-code", group: .residual, title: "Malware in the project's own code",
                 risk: "Fake interview tasks often hide the payload in the application itself — server start-up code, tests or build scripts — so it runs when you run the project.",
                 handling: .notCovered, handlingDetail: "Read the code before running it, and run it only with “Try It in a Sandbox”: a Linux container that sees a copy of the project and nothing of your Mac.",
                 severity: .critical),
        Loophole(id: "residual-dependencies", group: .residual, title: "Malicious dependencies",
                 risk: "npm install can fetch typosquatted or compromised packages named in package.json.",
                 handling: .notCovered, handlingDetail: "Check unfamiliar dependencies, and run npm install only inside GitStrip's sandbox (or with --ignore-scripts).",
                 severity: .high),
        Loophole(id: "residual-original-archive", group: .residual, title: "Using the original archive",
                 risk: "Only the cleaned copy is safe. Extracting the original with any tool brings everything back.",
                 handling: .notCovered, handlingDetail: "Delete the original after cleaning, or keep it zipped as evidence.",
                 severity: .high),
        Loophole(id: "residual-kept", group: .residual, title: "Items you chose to keep",
                 risk: "Anything you keep stays in the cleaned copy and can run.",
                 handling: .notCovered, handlingDetail: "Listed on the result screen.",
                 severity: .high),
        Loophole(id: "residual-git-version", group: .residual, title: "Bugs in git itself",
                 risk: "Old git versions have had bugs that let a malicious repository run code on clone or checkout (for example CVE-2024-32002).",
                 handling: .notCovered, handlingDetail: "Keep git up to date.",
                 severity: .high),
        Loophole(id: "residual-heuristics", group: .residual, title: "Risk ratings are pattern matches",
                 risk: "A low rating does not mean safe: patterns can be evaded. Removal does not depend on the rating.",
                 handling: .notCovered, handlingDetail: "Everything listed is removed by default, whatever its rating.",
                 severity: .info),
        Loophole(id: "residual-viewer-exploits", group: .residual, title: "Exploits in image and PDF viewers",
                 risk: "A crafted image, font or PDF can attack a bug in the program that opens it. GitStrip never renders the files it checks, but your viewer will.",
                 handling: .notCovered, handlingDetail: "Keep macOS and your apps up to date; avoid opening documents that came with an untrusted project.",
                 severity: .caution),
        Loophole(id: "residual-disk-images", group: .residual, title: "Disk images and installers",
                 risk: ".dmg disk images and .pkg installers can contain anything, and installers run scripts as administrator.",
                 handling: .notCovered, handlingDetail: "Removed when found inside an archive; a top-level one is refused. Do not open disk images or installers from a job contact.",
                 severity: .high),
        Loophole(id: "residual-race", group: .residual, title: "Running something before the check finishes",
                 risk: "Automatic checks start once a download has finished. Anything opened or extracted with another tool before GitStrip has moved the file can already have run.",
                 handling: .notCovered, handlingDetail: "Wait for GitStrip's notification before touching a new download.",
                 severity: .caution),
        Loophole(id: "residual-other-runners", group: .residual, title: "Things you run yourself",
                 risk: "Makefiles, docker-compose files, shell scripts and README instructions run whatever they contain when you run them.",
                 handling: .notCovered, handlingDetail: "Read before you run.",
                 severity: .caution),
    ]
}
