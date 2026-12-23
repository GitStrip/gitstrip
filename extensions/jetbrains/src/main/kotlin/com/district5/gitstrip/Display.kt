package com.district5.gitstrip

/** Turns findings into plain text for Swing text components. Nothing here is ever rendered as HTML. */
object Display {
    /**
     * Makes invisible and direction-changing characters visible (`⟦U+202E⟧`), and control characters other
     * than new lines and tabs, so text cannot hide what it says.
     */
    fun visible(text: String): String {
        val out = StringBuilder(text.length)
        for (ch in text) {
            val code = ch.code
            val hidden = (code < 0x20 && ch != '\n' && ch != '\t') || code == 0x7F ||
                code in 0x80..0x9F || code in 0x200B..0x200F || code in 0x202A..0x202E ||
                code in 0x2060..0x2069 || code == 0xFEFF || code == 0x00AD || code == 0x061C
            if (hidden && ch != '\r') out.append("⟦U+%04X⟧".format(code)) else if (ch != '\r') out.append(ch)
        }
        return out.toString()
    }

    /** The path to show: without the scanned folder's own name in front, if the scanner added it. */
    fun path(f: Finding, rootName: String): String {
        val p = if (rootName.isNotEmpty() && f.path.startsWith("$rootName/")) f.path.removePrefix("$rootName/") else f.path
        return if (f.container.isEmpty()) p else "${f.container} ▸ $p"
    }

    fun listLabel(f: Finding, rootName: String): String =
        visible("[${f.riskLevel.label}] ${path(f, rootName)} — ${f.title}").replace('\n', ' ')

    fun details(f: Finding, rootName: String): String = buildString {
        appendLine(f.title)
        appendLine()
        appendLine("Risk: ${f.riskLevel.label}" + if (f.action == "remove") " (GitStrip removes this from a cleaned copy)" else " (read it: GitStrip cannot clean this)")
        appendLine("Path: ${path(f, rootName)}")
        if (f.container.isNotEmpty()) appendLine("Inside the archive: ${f.container} (only a risk once extracted)")
        if (f.kind == "gitHistory") appendLine("In git history: not on disk now, but switching branch, tag or stash would put it there.")
        if (f.trigger.isNotEmpty()) appendLine("Runs on: ${f.trigger}")
        Decision.runsOnlyWhenAsked[f.rule]?.takeIf { f.container.isEmpty() }?.let { appendLine("Not a warning on open: $it") }
        appendLine()
        if (f.summary.isNotEmpty()) appendLine(f.summary).also { appendLine() }
        if (f.indicators.isNotEmpty()) {
            appendLine("Why:")
            f.indicators.forEach { s ->
                val lines = if (s.lines.isEmpty()) "" else " (line${if (s.lines.size > 1) "s" else ""} ${s.lines.joinToString(", ")})"
                appendLine("  • [${Risk.of(s.risk).label}] ${s.title}$lines")
            }
            appendLine()
        }
        f.excerpt?.takeIf { it.isNotEmpty() }?.let {
            appendLine("Start of the file (shown as text, never run):")
            appendLine("────────────────────────────────────────")
            appendLine(it)
        }
    }.let(::visible)

    fun counts(findings: List<Finding>): String {
        val byRisk = findings.groupingBy { it.riskLevel }.eachCount()
        return Risk.entries.reversed().filter { (byRisk[it] ?: 0) > 0 }.joinToString(", ") { "${byRisk[it]} ${it.label.lowercase()}" }
    }
}
