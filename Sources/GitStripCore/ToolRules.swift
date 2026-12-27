import Foundation

/// Editor, AI assistant and tool files that are not needed to review code and can run commands.
/// Each rule names a `LoopholeCatalogue` entry. Matching is by file or folder name, case-insensitive,
/// anywhere in the project outside git folders and node_modules.
public struct ToolRule {
    let loophole: String
    let trigger: String
    /// Exact names (lowercased).
    let names: Set<String>
    /// Name suffixes (lowercased), e.g. ".code-workspace".
    let suffixes: [String]
    let isDirectory: Bool
    /// A regular expression the whole lowercased name must match, for families of names (mise.dev.toml).
    var pattern: String? = nil
    /// The folders the item must sit directly inside, outermost first (for example [".github", "hooks"]),
    /// for names that are only special in one place. Empty for anywhere.
    var within: [String] = []

    /// `parents` are the names of the folders above the item, outermost first; only rules with
    /// `within` look at them.
    public static func match(name: String, isDirectory: Bool, parents: [String] = []) -> ToolRule? {
        let lower = name.lowercased()
        let lowerParents = parents.map { $0.lowercased() }
        return all.first { rule in
            rule.isDirectory == isDirectory
                && (rule.within.isEmpty || Array(lowerParents.suffix(rule.within.count)) == rule.within)
                && (rule.names.contains(lower) || rule.suffixes.contains { lower.hasSuffix($0) }
                    || rule.pattern.map { lower.range(of: "^(?:" + $0 + ")$", options: .regularExpression) != nil } == true)
        }
    }

    /// A folder of mise settings (mise/config.toml, .config/mise/config.toml), which mise reads like mise.toml.
    static let miseFolder = all.first { $0.loophole == "shell-env" && $0.isDirectory }!

    /// A Python environment found by its contents (pyvenv.cfg or conda-meta) rather than its name.
    static let pythonEnvironment = all.first { $0.loophole == "python-venv" }!
    /// A dist, build or out folder recognised as bundler output by its contents rather than its name.
    static let buildOutput = all.first { $0.loophole == "build-output" }!

    /// Folders that web frameworks and their build tools generate (Nuxt and Nitro, Next.js, SvelteKit,
    /// Angular, Vercel, Netlify, Docusaurus, Vinxi, Wrangler, Turborepo, Parcel). Their bundled code
    /// matches malware patterns by nature, so it is summarised on one item instead of file by file.
    static let buildOutputFolders: Set<String> = [".output", ".nuxt", ".next", ".svelte-kit", ".angular", ".vercel",
                                                  ".netlify", ".docusaurus", ".vinxi", ".wrangler", ".turbo", ".parcel-cache"]

    static let all: [ToolRule] = [
        // Folders
        ToolRule(loophole: "vscode", trigger: loc("opening the folder in VS Code (tasks, settings and MCP servers)"),
                 names: [".vscode"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "jetbrains", trigger: loc("opening or running the project in a JetBrains IDE"),
                 names: [".idea"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "other-editors", trigger: loc("opening the project in that editor"),
                 names: [".fleet", ".zed", ".nova", ".theia", ".kiro", ".helix", ".sourcekit-lsp"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "devcontainer", trigger: loc("\"Reopen in Container\" — initializeCommand even runs on your Mac"),
                 names: [".devcontainer"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "ai-assistant", trigger: loc("opening the project with an AI coding assistant (hooks, MCP servers, instructions)"),
                 names: [".claude", ".cursor", ".windsurf", ".continue", ".gemini", ".codex", ".roo", ".clinerules",
                         ".amazonq", ".aider.conf.d", ".junie", ".augment", ".opencode", ".qwen", ".trae", ".kilocode",
                         ".factory", ".crush", ".qoder", ".goose", ".openhands", ".aiassistant",
                         // Codex and other assistants load skills (instructions plus scripts) from .agents/skills.
                         ".agents",
                         // Antigravity still loads rules, workflows and skills from the older .agent folder; a
                         // workflow step marked // turbo runs its command without asking.
                         ".agent",
                         // Amp (.amp/settings.json), Mistral Vibe (.vibe/config.toml) and Tabnine
                         // (.tabnine/mcp_servers.json) read MCP servers, which start programs, from the project.
                         ".amp", ".vibe", ".tabnine",
                         // Pi loads TypeScript extensions (.pi/extensions), skills, prompts and settings from
                         // the project once it is trusted; extensions run with your permissions.
                         ".pi"],
                 suffixes: [], isDirectory: true),
        // GitHub Copilot loads agent skills from .github/skills, as Claude Code does from .claude/skills.
        ToolRule(loophole: "ai-assistant", trigger: loc("opening the project with an AI coding assistant (hooks, MCP servers, instructions)"),
                 names: ["skills"], suffixes: [], isDirectory: true, within: [".github"]),
        ToolRule(loophole: "shell-env", trigger: loc("cd into the folder with mise installed"),
                 names: [".mise"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "package-manager-config", trigger: loc("any yarn command"),
                 names: [".yarn"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "node-modules", trigger: loc("npm start, tests, builds and editors load code from here"),
                 names: ["node_modules"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "build-output", trigger: loc("npm start, npm run preview and deploy scripts run the built code in here"),
                 names: ToolRule.buildOutputFolders, suffixes: [], isDirectory: true),
        ToolRule(loophole: "python-venv", trigger: loc("opening the folder in VS Code (the Python extension starts this environment's Python) or any python command run in it"),
                 names: [".venv", "venv"], suffixes: [], isDirectory: true),
        ToolRule(loophole: "cargo-config", trigger: loc("cargo build or cargo check — which VS Code's Rust extension runs by itself when the folder opens"),
                 names: [".cargo"], suffixes: [], isDirectory: true),

        // Files
        ToolRule(loophole: "vscode", trigger: loc("opening the workspace in VS Code"),
                 names: [], suffixes: [".code-workspace"], isDirectory: false),
        // The older file-based JetBrains project format keeps what .idea holds (run configurations with
        // before-launch tasks, external tools, startup tasks) in project.ipr and project.iws.
        ToolRule(loophole: "jetbrains", trigger: loc("opening or running the project in a JetBrains IDE"),
                 names: [], suffixes: [".ipr", ".iws"], isDirectory: false),
        ToolRule(loophole: "other-editors", trigger: loc("opening the project in Sublime Text"),
                 names: [], suffixes: [".sublime-project", ".sublime-workspace"], isDirectory: false),
        ToolRule(loophole: "other-editors", trigger: loc("opening the folder in Neovim, Vim or Emacs (once trusted, or with exrc on)"),
                 names: [".nvim.lua", ".nvimrc", ".exrc", ".lazy.lua", ".vimrc", ".dir-locals.el", ".dir-locals-2.el"],
                 suffixes: [], isDirectory: false),
        ToolRule(loophole: "devcontainer", trigger: loc("\"Reopen in Container\""),
                 names: [".devcontainer.json"], suffixes: [], isDirectory: false),
        ToolRule(loophole: "ai-assistant", trigger: loc("opening the project with an AI coding assistant"),
                 names: [".mcp.json", "claude.md", "claude.local.md", "agents.md", "gemini.md", ".cursorrules",
                         ".windsurfrules", ".clinerules", ".aider.conf.yml", ".aiderrules", "copilot-instructions.md",
                         "opencode.json", "opencode.jsonc", "crush.json", ".crush.json", "agent.md", ".goosehints",
                         ".roomodes", ".kilocodemodes", "agents.override.md", "warp.md", "qwen.md", "crush.md", ".rules",
                         ".augment-guidelines", ".continuerc.json"],
                 // Roo Code reads .roorules and .roorules-<mode>.
                 suffixes: [], isDirectory: false, pattern: #"\.roorules(-[a-z0-9_-]+)?"#),
        // Copilot CLI and the Copilot coding agent run the commands in .github/hooks/*.json when a session
        // starts, and Copilot Chat adds .github/instructions/*.instructions.md to every matching request,
        // as it does copilot-instructions.md.
        ToolRule(loophole: "ai-assistant", trigger: loc("opening the project with an AI coding assistant"),
                 names: [], suffixes: [".json"], isDirectory: false, within: [".github", "hooks"]),
        ToolRule(loophole: "ai-assistant", trigger: loc("opening the project with an AI coding assistant"),
                 names: [], suffixes: [".instructions.md"], isDirectory: false, within: [".github", "instructions"]),
        ToolRule(loophole: "shell-env", trigger: loc("cd into the folder with direnv or mise installed"),
                 names: [".envrc", ".mise.toml", "mise.toml", ".mise.local.toml", "mise.local.toml", ".env.sh", ".rtx.toml",
                         ".autoenv.zsh", ".autoenv_leave.zsh"],
                 // mise also reads mise.<environment>.toml (mise.dev.toml, .mise.test.local.toml…).
                 suffixes: [], isDirectory: false, pattern: #"\.?(mise|rtx)\.[a-z0-9_-]+(\.local)?\.toml"#),
        // R runs .Rprofile from the folder it starts in, and .Renviron can point R_PROFILE_USER at any
        // file. RStudio and Positron start R in the project folder as soon as a project is opened.
        ToolRule(loophole: "shell-env", trigger: loc("opening the project in RStudio or Positron, or starting R in the folder"),
                 names: [".rprofile", ".renviron"], suffixes: [], isDirectory: false),
        ToolRule(loophole: "package-manager-config", trigger: loc("npm, yarn or pnpm commands"),
                 names: [".yarnrc.yml", ".yarnrc", ".npmrc", ".pnpmfile.cjs", ".pnpmfile.mjs", ".pnpmfile.js", "bunfig.toml"],
                 suffixes: [], isDirectory: false),
        ToolRule(loophole: "hook-manager-config", trigger: loc("pre-commit install, lefthook install or npm install"),
                 names: [".pre-commit-config.yaml", ".pre-commit-config.yml", "lefthook.yml", "lefthook.yaml",
                         ".lefthook.yml", ".lefthook.yaml", "lefthook-local.yml", ".simple-git-hooks.json",
                         "lefthook.json", "lefthook.jsonc", "lefthook.toml", ".lefthook.json", ".lefthook.jsonc", ".lefthook.toml",
                         "lefthook-local.yaml", "lefthook-local.json", "lefthook-local.jsonc", "lefthook-local.toml",
                         ".lefthook-local.yml", ".lefthook-local.yaml", ".lefthook-local.json", ".lefthook-local.toml",
                         ".simple-git-hooks.js", ".simple-git-hooks.cjs", "simple-git-hooks.json", "simple-git-hooks.js",
                         ".huskyrc", ".huskyrc.json", ".huskyrc.js", "overcommit.yml", ".overcommit.yml"],
                 suffixes: [], isDirectory: false),
    ]
}
