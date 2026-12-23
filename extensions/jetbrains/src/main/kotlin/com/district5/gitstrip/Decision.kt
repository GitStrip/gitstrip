package com.district5.gitstrip

import java.security.MessageDigest

/** The pure rules that decide how loudly to warn. */
object Decision {
    private val loudRisks = setOf("high", "critical")

    /**
     * A finding earns the prominent warning when it is on disk in the project (not inside an archive), is not
     * only in git history, and either GitStrip would strip it or it is rated high or critical.
     */
    fun isProminent(f: Finding): Boolean =
        f.container.isEmpty() && f.kind != "gitHistory" && f.rule !in runsOnlyWhenAsked &&
            (f.action == "remove" || f.risk.lowercase() in loudRisks)

    /**
     * Rules for things that never run just because the project was opened: a dev container runs only when you
     * choose to reopen in a container, and bundled node_modules only when the project or its scripts are run.
     * They are kept in the details and the quiet note, never the prominent warning (same as the VS Code extension).
     */
    val runsOnlyWhenAsked: Map<String, String> = mapOf(
        "devcontainer" to "A dev container runs nothing until you choose \"Reopen in Container\" (its initializeCommand then runs on your own computer).",
        "node-modules" to "Bundled node_modules run nothing until you run the project, its tests, builds or npm scripts.",
    )

    fun isRunsOnlyWhenAsked(f: Finding): Boolean = f.container.isEmpty() && f.rule in runsOnlyWhenAsked

    fun prominent(findings: List<Finding>): List<Finding> = findings.filter(::isProminent)

    /** The rest: inside archives, in git history, or low-risk warnings. Shown in a quiet note only. */
    fun quiet(findings: List<Finding>): List<Finding> = findings.filterNot(::isProminent)

    fun isHistory(f: Finding): Boolean = f.kind == "gitHistory"

    fun isInArchive(f: Finding): Boolean = f.container.isNotEmpty()

    /** sha256 of the sorted `rule|path|risk` lines: what "I Know This Project" remembers. */
    fun fingerprint(findings: List<Finding>): String {
        val text = findings.map { "${it.rule}|${it.path}|${it.risk}" }.sorted().joinToString("\n")
        return MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }

    /** The key a known project is stored under: its canonical path plus which check produced the fingerprint. */
    fun knownKey(canonicalPath: String, source: Source): String = "${source.id}|$canonicalPath"

    /** Findings sorted for display: most serious first, then by path. */
    fun sorted(findings: List<Finding>): List<Finding> =
        findings.sortedWith(compareByDescending<Finding> { it.riskLevel.ordinal }.thenBy { it.container }.thenBy { it.path })
}
