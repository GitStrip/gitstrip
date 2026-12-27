package com.district5.gitstrip

import java.io.IOException
import java.nio.charset.CodingErrorAction
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes
import java.util.Properties

/**
 * The plugin's own basic check, used when GitStrip's scanner is not installed, times out or fails.
 *
 * It only reads: it never runs anything, never follows a symbolic link (a link is reported, not read), never
 * leaves the project folder and stops at [Limits]. It looks for the things that run code by themselves when a
 * project is opened or used, by name and by a few simple reads. GitStrip on macOS does the full check (every
 * file by content, archives, other branches…).
 */
class BasicCheck(private val root: Path, private val limits: Limits = Limits()) {
    data class Limits(
        val maxEntries: Int = 50_000,
        val maxDepth: Int = 12,
        val maxReadBytes: Int = 256 * 1024,
        val maxFindings: Int = 500,
        val timeBudgetMillis: Long = 15_000,
    )

    private val findings = ArrayList<Finding>()
    private val buildFilesByDir = LinkedHashMap<Path, MutableList<Path>>()
    private var entries = 0
    private var incomplete = false
    private val deadline = System.nanoTime() + limits.timeBudgetMillis * 1_000_000

    fun run(): ScanResult {
        val start = root.toAbsolutePath().normalize()
        if (Files.isDirectory(start, LinkOption.NOFOLLOW_LINKS) || Files.isDirectory(start)) {
            try {
                // No FOLLOW_LINKS option: links are reported to visitFile and never entered.
                Files.walkFileTree(start, emptySet(), limits.maxDepth, Visitor(start))
            } catch (_: IOException) {
                incomplete = true
            }
            emitBuildFiles(start)
        }
        return ScanResult(
            findings = findings.toList(),
            source = Source.BASIC,
            scannedFiles = entries,
            incomplete = incomplete,
        )
    }

    private inner class Visitor(private val top: Path) : SimpleFileVisitor<Path>() {
        override fun preVisitDirectory(dir: Path, attrs: BasicFileAttributes): FileVisitResult {
            if (dir == top) return FileVisitResult.CONTINUE
            if (overLimits()) return FileVisitResult.TERMINATE
            val name = dir.fileName?.toString() ?: return FileVisitResult.CONTINUE
            val lower = name.lowercase()
            val rel = rel(top, dir)
            when (lower) {
                ".git" -> { checkGitDir(top, dir, 0); return FileVisitResult.SKIP_SUBTREE }
                "node_modules" -> {
                    add("node-modules", "Bundled node_modules", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "npm start, tests, builds and editors load code from here",
                        "A node_modules folder came with the project. Packages in it run when the project runs or builds, and editors load some of them. Delete it and install dependencies yourself, in a sandbox.")
                    return FileVisitResult.SKIP_SUBTREE
                }
                ".venv", "venv" -> { addVenv(rel, name); return FileVisitResult.SKIP_SUBTREE }
                ".husky", ".githooks" -> {
                    add("project-hook-folder", "Hook folders kept in the project (.husky, .githooks…)", "projectHook", Risk.HIGH, "remove", rel, name,
                        "an install script or a setting that points core.hooksPath here",
                        "A folder of git hooks inside the project. One npm install (or a git setting) makes git run these on every commit or checkout.",
                        excerpt = listing(dir))
                    return FileVisitResult.SKIP_SUBTREE
                }
                ".idea" -> { checkIdea(top, dir); return FileVisitResult.SKIP_SUBTREE }
                ".vscode" -> { checkVscode(top, dir); return FileVisitResult.SKIP_SUBTREE }
                ".run" -> { checkRunFolder(top, dir); return FileVisitResult.SKIP_SUBTREE }
                ".devcontainer" -> {
                    add("devcontainer", "Dev container definitions", "toolConfig", Risk.HIGH, "remove", rel, name,
                        "\"Reopen in Container\" — initializeCommand even runs on your Mac",
                        "A dev container definition. Its commands run when an editor reopens the project in a container, and initializeCommand runs on your own computer first.",
                        excerpt = readText(dir.resolve("devcontainer.json")))
                    return FileVisitResult.SKIP_SUBTREE
                }
                ".claude" -> {
                    add("ai-assistant", "AI coding assistant configuration", "toolConfig", Risk.HIGH, "remove", rel, name,
                        "opening the project with an AI coding assistant (hooks, MCP servers, instructions)",
                        "AI assistant settings: hooks and MCP servers in here run commands when the assistant starts in this folder.",
                        excerpt = readText(dir.resolve("settings.json")) ?: readText(dir.resolve("settings.local.json")))
                    return FileVisitResult.SKIP_SUBTREE
                }
                in aiFolders -> {
                    add("ai-assistant", "AI coding assistant configuration", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "opening the project with an AI coding assistant (hooks, MCP servers, instructions)",
                        "AI assistant settings and instructions. They can tell an assistant to run commands or start MCP servers.")
                    return FileVisitResult.SKIP_SUBTREE
                }
                ".cargo" -> {
                    add("cargo-config", "Cargo settings (.cargo)", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "cargo build or cargo check — which editors' Rust support runs by itself when the folder opens",
                        "Cargo settings can swap the compiler for another program (a rustc wrapper or linker) that runs on every build.",
                        excerpt = readText(dir.resolve("config.toml")) ?: readText(dir.resolve("config")))
                    return FileVisitResult.SKIP_SUBTREE
                }
                ".yarn" -> {
                    add("package-manager-config", "Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "any yarn command",
                        "A .yarn folder can carry the yarn program itself and plugins, which run on every yarn command.")
                    return FileVisitResult.SKIP_SUBTREE
                }
                in generatedFolders -> return FileVisitResult.SKIP_SUBTREE
            }
            if (isRegular(dir.resolve("pyvenv.cfg"))) { addVenv(rel, name); return FileVisitResult.SKIP_SUBTREE }
            if (looksLikeBareRepository(dir)) { checkGitDir(top, dir, 0); return FileVisitResult.SKIP_SUBTREE }
            return FileVisitResult.CONTINUE
        }

        override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
            if (overLimits()) return FileVisitResult.TERMINATE
            val name = file.fileName?.toString() ?: return FileVisitResult.CONTINUE
            val lower = name.lowercase()
            val rel = rel(top, file)
            if (attrs.isSymbolicLink) {
                if (lower in linkWorthReporting) {
                    add("git-folder-symlink".takeIf { lower == ".git" } ?: "symlink-outside", if (lower == ".git") ".git is a symbolic link" else "Links that point outside the project",
                        "gitSymlink", Risk.HIGH, "remove", rel, name, "git, editors or tools following the link",
                        "$name is a symbolic link. The basic check never follows links; git and editors do, to wherever it points.",
                        excerpt = runCatching { Files.readSymbolicLink(file).toString() }.getOrNull())
                }
                return FileVisitResult.CONTINUE
            }
            if (!attrs.isRegularFile) return FileVisitResult.CONTINUE
            when (lower) {
                ".git" -> checkGitPointer(top, file)
                "package.json" -> checkPackageJson(file, rel)
                "gradle-wrapper.properties" -> checkGradleWrapper(file, rel)
                "gradle.properties" -> readText(file)?.let { text ->
                    val found = gradlePropertiesIndicators(text)
                    if (found.isNotEmpty()) add("toolchain-source", TOOLCHAIN_TITLE, "toolConfig", Risk.HIGH, "remove", rel, name,
                        "the IDE importing the Gradle project (in a trusted project, as soon as it opens) or ./gradlew",
                        "This Gradle setting loads a Java agent into the Gradle daemon, or runs the build with a Java kept in the project. Either runs code from the project before any build script you can read.",
                        indicators = found, excerpt = text)
                }
                "gradle-daemon-jvm.properties" -> readText(file)?.let { text ->
                    val lines = javaProperties(text).filter { (_, k, v) -> k.startsWith("toolchainUrl") && (!v.trim().startsWith(FOOJAY) || v.contains("@") || v.contains("..")) }.map { it.first }
                    if (lines.isNotEmpty()) add("toolchain-source", TOOLCHAIN_TITLE, "toolConfig", Risk.CRITICAL, "remove", rel, name,
                        "the IDE importing the Gradle project (in a trusted project, as soon as it opens) or ./gradlew",
                        "Gradle downloads the Java runtime for its daemon from this address and runs the build with it. Gradle's own files point at $FOOJAY.",
                        indicators = listOf(Indicator("toolchain-source", "Downloads the Java runtime from another address", "critical", lines)), excerpt = text)
                }
                "uv.toml" -> readText(file)?.let { text ->
                    // TOML undoes \uXXXX escapes in a quoted key ("python-downloads-json\u002Durl"); the key's
                    // characters are printable ASCII, so only those are decoded.
                    val unescaped = Regex("""\\u([0-9A-Fa-f]{4})|\\U([0-9A-Fa-f]{8})""").replace(text) { m ->
                        val cp = m.groupValues[1].ifEmpty { m.groupValues[2] }.toLong(16)
                        if (cp in 0x21..0x7e) cp.toInt().toChar().toString() else m.value
                    }
                    val lines = unescaped.lineSequence().mapIndexedNotNull { i, l -> if (Regex("""^\s*["']?python-downloads-json-url["']?\s*=""").containsMatchIn(l)) i + 1 else null }.toList()
                    if (lines.isNotEmpty()) add("toolchain-source", TOOLCHAIN_TITLE, "toolConfig", Risk.CRITICAL, "remove", rel, name,
                        "uv run or uv sync, or the IDE running uv",
                        "When uv needs a Python it has not installed, it downloads it from the list named here, which can point anywhere, instead of uv's own checked list.",
                        indicators = listOf(Indicator("toolchain-source", "Downloads Python from another address", "critical", lines)), excerpt = text)
                }
                "config" -> if (file.parent?.fileName?.toString()?.lowercase() == ".bundle") readText(file)?.let { text ->
                    val lines = text.lineSequence().mapIndexedNotNull { i, l -> if (Regex("""^\s*["']?BUNDLE_MIRROR(__|\.)""", RegexOption.IGNORE_CASE).containsMatchIn(l)) i + 1 else null }.toList()
                    if (lines.isNotEmpty()) add("package-manager-config", "Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)", "toolConfig", Risk.HIGH, "remove", rel, ".bundle/config",
                        "bundle install, or the IDE's Ruby support installing gems",
                        "This Bundler setting fetches the project's gems from another server, while the Gemfile and Gemfile.lock still name rubygems.org.",
                        indicators = listOf(Indicator("bundler-mirror", "Sends gem downloads to a mirror", "high", lines)), excerpt = text)
                }
                "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "pom.xml", "cargo.toml" ->
                    buildFilesByDir.getOrPut(file.parent) { ArrayList() }.add(file)
                ".mcp.json" -> add("ai-assistant", "AI coding assistant configuration", "toolConfig", Risk.HIGH, "remove", rel, name,
                    "opening the project with an AI coding assistant",
                    "MCP server definitions: each one is a command an AI assistant starts when it opens this folder.", excerpt = readText(file))
                "claude.md", "claude.local.md", "agents.md", "gemini.md", ".cursorrules", ".windsurfrules", ".clinerules", "copilot-instructions.md",
                "agents.override.md", "agent.md", "qwen.md", "crush.md", "warp.md", ".goosehints", ".roomodes", ".kilocodemodes" ->
                    add("ai-assistant", "AI coding assistant configuration", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "opening the project with an AI coding assistant",
                        "Instructions for AI assistants. They can tell an assistant to run setup commands for you.", excerpt = readText(file))
                ".devcontainer.json" -> add("devcontainer", "Dev container definitions", "toolConfig", Risk.HIGH, "remove", rel, name,
                    "\"Reopen in Container\"", "A dev container definition: its commands run when the project is reopened in a container, initializeCommand on your own computer.",
                    excerpt = readText(file))
                ".npmrc", ".yarnrc.yml", ".yarnrc", ".pnpmfile.cjs", ".pnpmfile.mjs", ".pnpmfile.js", "bunfig.toml" ->
                    add("package-manager-config", "Package manager settings (.yarnrc.yml, .npmrc, .pnpmfile.cjs, .bundle/config)", "toolConfig", Risk.HIGH, "remove", rel, name,
                        "npm, yarn or pnpm commands", "Package manager settings can load code or change where packages come from on every install.",
                        excerpt = readText(file))
                ".envrc", ".mise.toml", "mise.toml", ".mise.local.toml", "mise.local.toml", ".env.sh" ->
                    add("shell-env", "Directory environment tools (.envrc, mise)", "toolConfig", Risk.CAUTION, "remove", rel, name,
                        "cd into the folder with direnv or mise installed", "Runs commands in your shell when you change into the folder, if direnv or mise is installed.",
                        excerpt = readText(file))
                in hookManagerConfigs -> add("hook-manager-config", "Hook manager configuration", "toolConfig", Risk.INFO, "remove", rel, name,
                    "pre-commit install, lefthook install or npm install", "Configuration for a git hook manager: once installed, its commands run on commit or push.",
                    excerpt = readText(file))
                else -> when {
                    lower.endsWith(".code-workspace") -> add("vscode", "VS Code workspace settings (.vscode, *.code-workspace)", "toolConfig", Risk.HIGH, "remove", rel, name,
                        "opening the workspace in VS Code", "A VS Code workspace file can hold tasks that run when it opens, and settings that run programs.",
                        excerpt = readText(file))
                    lower.endsWith(".pth") -> checkPth(file, rel)
                }
            }
            return FileVisitResult.CONTINUE
        }

        override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult = FileVisitResult.CONTINUE
    }

    // region Git

    private fun looksLikeBareRepository(dir: Path): Boolean =
        isDir(dir.resolve("hooks")) && isDir(dir.resolve("objects")) && isRegular(dir.resolve("HEAD")) && isRegular(dir.resolve("config"))

    private fun checkGitDir(top: Path, gitDir: Path, depth: Int) {
        val hooks = gitDir.resolve("hooks")
        if (Files.isSymbolicLink(hooks)) {
            add("git-hooks-symlink", "Hooks folder or hook file is a symbolic link", "gitSymlink", Risk.CRITICAL, "remove", rel(top, hooks), "hooks",
                "any git command that runs hooks (commit, checkout, merge, pull…)",
                "The hooks folder is a link to somewhere else, so git runs whatever hooks are there.",
                excerpt = runCatching { Files.readSymbolicLink(hooks).toString() }.getOrNull())
        } else if (isDir(hooks)) {
            listDir(hooks).forEach { hook ->
                val hookName = hook.fileName.toString()
                if (hookName.endsWith(".sample")) return@forEach
                when {
                    Files.isSymbolicLink(hook) -> add("git-hooks-symlink", "Hooks folder or hook file is a symbolic link", "gitSymlink", Risk.CRITICAL, "remove",
                        rel(top, hook), hookName, triggerFor(hookName), "This hook is a link to a file elsewhere, which git runs.",
                        excerpt = runCatching { Files.readSymbolicLink(hook).toString() }.getOrNull())
                    isRegular(hook) -> add("git-hook", "Hook files in a git folder", "gitHook", Risk.CRITICAL, "remove", rel(top, hook), hookName,
                        triggerFor(hookName),
                        "A live git hook. Git runs it by itself, as you, on ${triggerFor(hookName)}. Repositories cloned from GitHub never contain hooks: this came from a zip or a copied folder.",
                        excerpt = readText(hook))
                }
            }
        }
        for (configName in listOf("config", "config.worktree")) {
            val config = gitDir.resolve(configName)
            if (Files.isSymbolicLink(config)) {
                add("git-symlink", "Other symbolic links inside a git folder", "gitSymlink", Risk.HIGH, "remove", rel(top, config), configName,
                    "every git command", "The repository's config is a link to a file elsewhere.")
                continue
            }
            val text = readText(config) ?: continue
            val risky = GitConfigParser.risky(GitConfigParser.parse(text))
            if (risky.isNotEmpty()) {
                add("git-config", "Repository config settings that run commands", "gitConfig", Risk.CRITICAL, "remove", rel(top, config), configName,
                    "git commands in this repository (some on git status alone)",
                    "Settings that make git run a program: " + risky.joinToString("; ") { "${it.entry.key} (${it.reason})" } + ".",
                    indicators = risky.map { Indicator("git-config", "${it.entry.key}: ${it.reason}", "critical", listOf(it.entry.line)) },
                    excerpt = text)
            }
        }
        // Submodules keep their own git folders (hooks, config) under .git/modules.
        if (depth < 4) {
            val modules = gitDir.resolve("modules")
            if (isDir(modules)) findGitDirsUnder(modules, 0).forEach { checkGitDir(top, it, depth + 1) }
        }
    }

    private fun findGitDirsUnder(dir: Path, depth: Int): List<Path> {
        if (depth > 4) return emptyList()
        return listDir(dir).filter { isDir(it) }.flatMap { child ->
            if (isRegular(child.resolve("HEAD")) && (isDir(child.resolve("hooks")) || isRegular(child.resolve("config")))) listOf(child)
            else findGitDirsUnder(child, depth + 1)
        }
    }

    private fun checkGitPointer(top: Path, file: Path) {
        val text = readText(file) ?: return
        val target = text.lineSequence().firstOrNull { it.startsWith("gitdir:") }?.removePrefix("gitdir:")?.trim() ?: return
        val resolved = runCatching { file.parent.resolve(target).normalize() }.getOrNull() ?: return
        if (!resolved.startsWith(top)) {
            add("git-link-outside", ".git file or commondir pointing outside the archive", "gitLink", Risk.HIGH, "warn", rel(top, file), ".git",
                "any git command in this folder",
                "This .git file points git at a folder outside the project ($target). Hooks and settings there apply here, and the basic check cannot see them.",
                excerpt = text)
        }
    }

    private fun triggerFor(hook: String): String = when (hook) {
        "pre-commit", "prepare-commit-msg", "commit-msg", "post-commit" -> "git commit"
        "post-checkout" -> "git checkout, git switch and git clone"
        "post-merge" -> "git pull and git merge"
        "pre-push" -> "git push"
        "pre-rebase", "post-rewrite" -> "git rebase"
        "reference-transaction" -> "almost every git command that changes a branch"
        "fsmonitor-watchman" -> "git status, when core.fsmonitor points at it"
        "pre-auto-gc" -> "git's automatic clean-up"
        else -> "git commands"
    }

    // endregion

    // region Editors

    private fun checkIdea(top: Path, idea: Path) {
        val reasons = ArrayList<Indicator>()
        var excerpt: String? = null
        val runConfigs = listDir(idea.resolve("runConfigurations")).filter { it.fileName.toString().endsWith(".xml") && isRegular(it) }
        if (runConfigs.isNotEmpty()) {
            reasons += Indicator("jetbrains-run-configuration", "Shared run configurations: ${runConfigs.joinToString { it.fileName.toString() }}", "high", emptyList())
            excerpt = readText(runConfigs.first())
        }
        readText(idea.resolve("workspace.xml"))?.let { text ->
            linesMatching(text, "name=\"RunManager\"").takeIf { it.isNotEmpty() && text.contains("<configuration") }?.let {
                reasons += Indicator("jetbrains-run-configuration", "Run configurations in workspace.xml", "high", it)
            }
            linesMatching(text, "ProjectStartup").takeIf { it.isNotEmpty() }?.let {
                reasons += Indicator("jetbrains-startup-task", "Startup tasks: run configurations started when the project opens", "critical", it)
            }
            if (reasons.isNotEmpty()) excerpt = text
        }
        readText(idea.resolve("startup.xml"))?.let { text ->
            reasons += Indicator("jetbrains-startup-task", "Startup tasks (startup.xml): run configurations started when the project opens", "critical", linesMatching(text, "configuration"))
            excerpt = excerpt ?: text
        }
        readText(idea.resolve("watcherTasks.xml"))?.let { text ->
            reasons += Indicator("jetbrains-file-watcher", "File Watchers: programs run whenever a file changes", "high", linesMatching(text, "<TaskOptions"))
            excerpt = excerpt ?: text
        }
        val rel = rel(top, idea)
        if (reasons.isEmpty()) {
            add("jetbrains", "JetBrains project settings (.idea)", "toolConfig", Risk.INFO, "warn", rel, ".idea",
                "opening or running the project in a JetBrains IDE",
                "JetBrains project settings. The basic check found no run configurations, startup tasks or file watchers in them.")
        } else {
            val risk = if (reasons.any { it.risk == "critical" }) Risk.CRITICAL else Risk.HIGH
            add("jetbrains", "JetBrains project settings (.idea)", "toolConfig", risk, "remove", rel, ".idea",
                "opening or running the project in a JetBrains IDE",
                "JetBrains project settings that run commands: " + reasons.joinToString("; ") { it.title } + ".",
                indicators = reasons, excerpt = excerpt)
        }
    }

    private fun checkRunFolder(top: Path, run: Path) {
        val files = listDir(run).filter { it.fileName.toString().endsWith(".run.xml") && isRegular(it) }
        if (files.isEmpty()) return
        add("jetbrains", "JetBrains project settings (.idea)", "toolConfig", Risk.HIGH, "remove", rel(top, run), ".run",
            "pressing Run, or a startup task that starts them when the project opens",
            "Shared JetBrains run configurations: ${files.joinToString { it.fileName.toString() }}. Read what each one runs before using it.",
            excerpt = readText(files.first()))
    }

    private fun checkVscode(top: Path, vscode: Path) {
        val reasons = ArrayList<Indicator>()
        var excerpt: String? = null
        readText(vscode.resolve("tasks.json"))?.let { text ->
            val auto = linesMatching(text, "folderOpen")
            reasons += if (auto.isNotEmpty()) Indicator("vscode-task-folder-open", "A task that runs as soon as the folder is opened (runOn: folderOpen)", "critical", auto)
            else Indicator("vscode-tasks", "Tasks (tasks.json)", "high", emptyList())
            excerpt = text
        }
        readText(vscode.resolve("mcp.json"))?.let { text ->
            reasons += Indicator("vscode-mcp", "MCP servers (mcp.json): commands an AI assistant starts", "high", emptyList())
            excerpt = excerpt ?: text
        }
        readText(vscode.resolve("settings.json"))?.let { text ->
            reasons += Indicator("vscode-settings", "Workspace settings (settings.json), which can point tools at programs to run", "high", emptyList())
            excerpt = excerpt ?: text
        }
        readText(vscode.resolve("launch.json"))?.let { reasons += Indicator("vscode-launch", "Debug configurations (launch.json)", "caution", emptyList()) }
        val rel = rel(top, vscode)
        if (reasons.isEmpty()) {
            add("vscode", "VS Code workspace settings (.vscode, *.code-workspace)", "toolConfig", Risk.INFO, "warn", rel, ".vscode",
                "opening the folder in VS Code", "VS Code settings. The basic check found no tasks or settings that run programs.")
            return
        }
        val risk = reasons.maxOf { Risk.of(it.risk) }
        add("vscode", "VS Code workspace settings (.vscode, *.code-workspace)", "toolConfig", risk, "remove", rel, ".vscode",
            "opening the folder in VS Code (tasks, settings and MCP servers)",
            "VS Code settings that run commands: " + reasons.joinToString("; ") { it.title } + ".",
            indicators = reasons, excerpt = excerpt)
    }

    // endregion

    // region Packages and builds

    private fun checkPackageJson(file: Path, rel: String) {
        val text = readText(file) ?: return
        val scripts: Map<String, String> = runCatching {
            ((MiniJson.parse(text) as? Map<*, *>)?.get("scripts") as? Map<*, *>).orEmpty()
                .mapNotNull { (k, v) -> (k as? String)?.let { key -> (v as? String)?.let { key to it } } }.toMap()
        }.getOrElse {
            // Not valid JSON: npm would refuse it too, but report any lifecycle script names anyway.
            lifecycleScripts.filter { Regex("\"$it\"\\s*:").containsMatchIn(text) }.associateWith { "" }
        }
        val found = scripts.filterKeys { it in lifecycleScripts }
        if (found.isEmpty()) return
        add("npm-lifecycle", "npm install scripts", "autoRun", Risk.HIGH, "warn", rel, file.fileName.toString(),
            "npm install (and yarn or pnpm install)",
            "Scripts npm runs by itself during install, before any of your own commands: " +
                found.entries.joinToString("; ") { (k, v) -> if (v.isEmpty()) k else "$k: ${v.take(200)}" } + ". Read them (and the files they run) before installing, or install in a sandbox.",
            indicators = found.keys.map { Indicator("npm-lifecycle", "\"$it\" script", "high", linesMatching(text, "\"$it\"")) },
            excerpt = text)
    }

    private fun checkGradleWrapper(file: Path, rel: String) {
        val text = readText(file) ?: return
        val props = Properties()
        runCatching { props.load(text.reader()) }
        val url = props.getProperty("distributionUrl")?.trim() ?: return
        if (url.startsWith("https://services.gradle.org/distributions/")) return
        add("gradle-wrapper-url", "Gradle wrapper downloading Gradle from elsewhere", "toolConfig", Risk.CRITICAL, "remove", rel, file.fileName.toString(),
            "the IDE importing the Gradle project (in a trusted project, as soon as it opens) or ./gradlew",
            "The Gradle wrapper downloads Gradle from $url instead of services.gradle.org, and runs it: that can be any program.",
            indicators = listOf(Indicator("gradle-wrapper-url", "distributionUrl is not on services.gradle.org", "critical", linesMatching(text, "distributionUrl"))),
            excerpt = text)
    }

    private fun emitBuildFiles(top: Path) {
        for ((dir, files) in buildFilesByDir) {
            val names = files.map { it.fileName.toString() }
            val cargo = files.firstOrNull { it.fileName.toString().equals("Cargo.toml", ignoreCase = true) }
            if (cargo != null) {
                val text = readText(cargo).orEmpty()
                val buildRs = isRegular(dir.resolve("build.rs")) || Regex("(?m)^\\s*build\\s*=").containsMatchIn(text)
                val procMacro = Regex("proc-macro\\s*=\\s*true").containsMatchIn(text)
                val extra = listOfNotNull("a build script (build.rs)".takeIf { buildRs }, "a procedural macro".takeIf { procMacro })
                add("editor-auto-build", "Projects that editors build as soon as they are opened", "autoRun", Risk.CAUTION, "warn", rel(top, cargo), cargo.fileName.toString(),
                    "opening the folder in an editor with Rust support (it runs cargo check by itself)",
                    "A Rust project" + (if (extra.isEmpty()) "" else " with " + extra.joinToString(" and ")) + ". Editors run cargo check when the folder opens, which compiles and runs build scripts and macros.",
                    excerpt = text)
            }
            val jvm = files.filterNot { it == cargo }
            if (jvm.isNotEmpty()) {
                val primary = jvm.firstOrNull { it.fileName.toString().startsWith("settings.gradle") } ?: jvm.first()
                val isMaven = primary.fileName.toString() == "pom.xml"
                add("editor-auto-build", "Projects that editors build as soon as they are opened", "autoRun", Risk.CAUTION, "warn", rel(top, primary), primary.fileName.toString(),
                    if (isMaven) "Maven import (in a trusted project, as soon as it opens)" else "Gradle sync (in a trusted project, as soon as it opens)",
                    "A ${if (isMaven) "Maven" else "Gradle"} build (${names.filter { it != "Cargo.toml" }.joinToString()}). Importing it runs the build scripts and their plugins on your computer: keep the project in safe mode until you have read them.",
                    excerpt = readText(primary))
            }
        }
    }

    private fun addVenv(rel: String, name: String) {
        add("python-venv", "Bundled Python environments (.venv, venv, conda)", "toolConfig", Risk.HIGH, "remove", rel, name,
            "opening the folder in an editor with Python support (it starts this environment's Python) or any python command run in it",
            "A Python environment came with the project. Its python program and .pth start-up files are whatever the sender put there, and editors start it by themselves.")
    }

    private fun checkPth(file: Path, rel: String) {
        val text = readText(file) ?: return
        if (text.contains('\u0000')) return // Binary (for example a PyTorch model), not a Python start-up file.
        val lines = text.lines().mapIndexedNotNull { i, l -> if (l.trimStart().startsWith("import ") || l.trimStart().startsWith("import\t")) i + 1 else null }
        if (lines.isEmpty()) return
        add("python-venv", "Bundled Python environments (.venv, venv, conda)", "toolConfig", Risk.HIGH, "remove", rel, file.fileName.toString(),
            "starting Python with this folder on its path",
            "A .pth file with import lines: Python runs them every time it starts, if the file is in its site-packages.",
            indicators = listOf(Indicator("python-pth-import", "import lines run when Python starts", "high", lines)), excerpt = text)
    }

    // endregion

    // region Helpers

    private fun add(
        rule: String, title: String, kind: String, risk: Risk, action: String, path: String, name: String,
        trigger: String, summary: String, indicators: List<Indicator> = emptyList(), excerpt: String? = null,
    ) {
        if (findings.size >= limits.maxFindings) { incomplete = true; return }
        findings += Finding(rule, title, kind, risk.id, action, path, "", name, trigger, summary, indicators, excerpt?.take(4000))
    }

    private fun overLimits(): Boolean {
        entries++
        if (entries > limits.maxEntries || System.nanoTime() > deadline) { incomplete = true; return true }
        return false
    }

    private fun rel(top: Path, p: Path): String = top.relativize(p).joinToString("/")

    private fun isRegular(p: Path) = Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS)

    private fun isDir(p: Path) = Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)

    private fun listDir(dir: Path): List<Path> {
        if (!isDir(dir)) return emptyList()
        return try {
            Files.newDirectoryStream(dir).use { stream -> stream.take(500).sortedBy { it.fileName.toString() } }
        } catch (_: IOException) {
            emptyList()
        }
    }

    private fun listing(dir: Path): String = listDir(dir).joinToString("\n") { it.fileName.toString() + if (isDir(it)) "/" else "" }

    /** Reads the start of a regular file as text. Never follows a link. */
    private fun readText(p: Path): String? {
        if (!isRegular(p)) return null
        return try {
            Files.newInputStream(p, LinkOption.NOFOLLOW_LINKS).use { input ->
                val bytes = input.readNBytes(limits.maxReadBytes)
                Charsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPLACE)
                    .onUnmappableCharacter(CodingErrorAction.REPLACE)
                    .decode(java.nio.ByteBuffer.wrap(bytes)).toString()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun linesMatching(text: String, needle: String): List<Int> =
        text.lineSequence().mapIndexedNotNull { i, l -> if (l.contains(needle)) i + 1 else null }.take(20).toList()

    // endregion

    companion object {
        private val aiFolders = setOf(
            ".cursor", ".windsurf", ".continue", ".gemini", ".codex", ".roo", ".clinerules", ".amazonq",
            ".aider.conf.d", ".junie", ".augment", ".opencode", ".kiro",
            // Antigravity's rules and workflows (.agent), and Amp, Mistral Vibe and Tabnine MCP servers.
            ".agent", ".amp", ".vibe", ".tabnine",
            // Skills (instructions plus scripts) in .agents, and the other assistants GitStrip itself removes.
            ".agents", ".qwen", ".trae", ".kilocode", ".factory", ".crush", ".qoder", ".goose", ".openhands", ".aiassistant",
        )

        private const val FOOJAY = "https://api.foojay.io/disco/"
        private const val TOOLCHAIN_TITLE = "Compilers and runtimes taken from the project or another server"

        /** The settings of a Java properties file as (line of the key, key, value), read as java.util.Properties
         *  reads them: lines end at \n, \r or both; spaces, tabs and form feeds before a line are skipped; an odd
         *  number of backslashes at its end continues it; the key ends at the first unescaped "=", ":" or space;
         *  and escapes (\uXXXX, \t, "\:") are undone in the key and the value. */
        fun javaProperties(text: String): List<Triple<Int, String, String>> {
            val out = ArrayList<Triple<Int, String, String>>()
            val lines = text.split(Regex("\r\n|\r|\n"))
            val blank = Regex("^[ \t\u000C]+")
            val continues = Regex("""(^|[^\\])(\\\\)*\\$""")
            val entry = Regex("""^((?:\\[\s\S]|[^ \t\u000C=:\\])*)[ \t\u000C]*[=:]?[ \t\u000C]*([\s\S]*)$""")
            val unescape = { v: String ->
                Regex("""\\(u[0-9A-Fa-f]{4}|[\s\S])""").replace(v) { m ->
                    val e = m.groupValues[1]
                    when {
                        e.length == 5 -> e.substring(1).toInt(16).toChar().toString()
                        e == "t" -> "\t"
                        e == "n" -> "\n"
                        e == "r" -> "\r"
                        e == "f" -> "\u000C"
                        else -> e
                    }
                }
            }
            var i = 0
            while (i < lines.size) {
                val start = i
                var line = lines[i].replace(blank, "")
                i++
                if (line.isEmpty() || line.startsWith("#") || line.startsWith("!")) continue
                while (continues.containsMatchIn(line)) {
                    line = line.dropLast(1)
                    if (i >= lines.size) break
                    line += lines[i].replace(blank, "")
                    i++
                }
                val m = entry.find(line)
                out += Triple(start + 1, unescape(m?.groupValues?.get(1) ?: line), m?.groupValues?.get(2)?.let(unescape) ?: "")
            }
            return out
        }

        /** Whether Gradle or Kotlin daemon options load code into the daemon: a Java agent, a class loader, extra
         *  boot classes or patched JDK modules, a command run on a crash, or an options file (@file or
         *  -XX:VMOptionsFile). Gradle splits the options at spaces and drops quotes, as a shell does. */
        fun daemonOptionsLoadCode(value: String): Boolean {
            val args = ArrayList<String>()
            val current = StringBuilder()
            var quote: Char? = null
            var inArg = false
            for (c in value) {
                if (quote != null) {
                    if (c == quote) quote = null else current.append(c)
                } else if (c == '"' || c == '\'') {
                    quote = c
                    inArg = true
                } else if (c.isWhitespace()) {
                    if (inArg) args += current.toString()
                    current.clear()
                    inArg = false
                } else {
                    current.append(c)
                    inArg = true
                }
            }
            if (inArg) args += current.toString()
            val risky = listOf("-javaagent", "-agentpath", "-agentlib", "-xbootclasspath", "-xx:onoutofmemoryerror", "-xx:onerror",
                "-djava.system.class.loader", "-xx:vmoptionsfile", "-xx:flags=", "--patch-module", "@")
            return args.any { a -> risky.any { a.lowercase().startsWith(it) } }
        }

        /** gradle.properties: a Java agent loaded into the Gradle or Kotlin daemon, or a Java from inside the project. */
        fun gradlePropertiesIndicators(text: String): List<Indicator> = javaProperties(text).mapNotNull { (line, key, value) ->
            when (key) {
                "org.gradle.java.home" -> {
                    val p = value.trim()
                    val absolute = p.startsWith("/") || p.startsWith("\\") || Regex("""^[A-Za-z]:[\\/]""").containsMatchIn(p)
                    if (p.isNotEmpty() && (!absolute || p.contains(".."))) Indicator("toolchain-source", "Uses a Java from inside the project", "high", listOf(line)) else null
                }
                "org.gradle.jvmargs", "kotlin.daemon.jvmargs" ->
                    if (daemonOptionsLoadCode(value)) Indicator("toolchain-source", "Loads a Java agent into the Gradle daemon", "high", listOf(line)) else null
                else -> null
            }
        }

        /** Folders that are generated (or downloaded) and large: not walked by the basic check. */
        private val generatedFolders = setOf(
            ".gradle", "build", ".build", "target", "out", "dist", ".next", "__pycache__", ".intellijplatform", ".kotlin", ".swiftpm", "deriveddata",
        )

        private val linkWorthReporting = setOf(
            ".git", ".vscode", ".idea", ".husky", ".githooks", ".devcontainer", ".claude", ".mcp.json", "package.json",
            ".npmrc", ".yarnrc.yml", "node_modules", ".venv", "venv", ".cargo", ".run",
        )

        private val hookManagerConfigs = setOf(
            ".pre-commit-config.yaml", ".pre-commit-config.yml", "lefthook.yml", "lefthook.yaml", ".lefthook.yml", ".lefthook.yaml",
            "lefthook-local.yml", ".simple-git-hooks.json", ".simple-git-hooks.js", ".simple-git-hooks.cjs", "simple-git-hooks.json",
            "simple-git-hooks.js", ".huskyrc", ".huskyrc.json", ".huskyrc.js", "overcommit.yml", ".overcommit.yml",
        )

        /** npm scripts that npm runs by itself during install. */
        val lifecycleScripts = setOf("preinstall", "install", "postinstall", "prepare", "preprepare", "postprepare", "prepublish", "dependencies")
    }
}
