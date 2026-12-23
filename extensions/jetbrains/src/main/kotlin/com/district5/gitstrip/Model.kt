package com.district5.gitstrip

/** Risk levels, in the order GitStrip uses (and in the same words as `gitstrip-scan --json`). */
enum class Risk(val id: String, val label: String) {
    INFO("info", "Info"),
    CAUTION("caution", "Caution"),
    HIGH("high", "High"),
    CRITICAL("critical", "Critical");

    companion object {
        fun of(id: String): Risk = entries.firstOrNull { it.id == id.lowercase() } ?: INFO
    }
}

/** One of the lines-and-rule signals GitStrip attaches to a finding. */
data class Indicator(val rule: String, val title: String, val risk: String, val lines: List<Int>)

/**
 * One finding, in the shape of `gitstrip-scan --json` (`findings[]`), so the full scan and the built-in
 * basic check share all the code that decides and displays.
 */
data class Finding(
    val rule: String,
    val title: String,
    val kind: String,
    val risk: String,
    /** "remove" (GitStrip strips it from a cleaned copy) or "warn" (read it: it cannot be cleaned). */
    val action: String,
    /** Path inside the scanned folder. */
    val path: String,
    /** Non-empty when the finding is inside an archive in the project: names that archive. */
    val container: String,
    val name: String,
    val trigger: String,
    val summary: String,
    val indicators: List<Indicator> = emptyList(),
    /** The start of the file as text. Shown as plain text, never run or rendered. */
    val excerpt: String? = null,
) {
    val riskLevel: Risk get() = Risk.of(risk)
}

/** Who produced a result. */
enum class Source(val id: String) {
    /** GitStrip's own scanner (`gitstrip-scan`), the full check. */
    GITSTRIP("gitstrip"),

    /** The plugin's built-in basic check, used when GitStrip is not installed or the scan failed. */
    BASIC("basic"),
}

data class ScanResult(
    val findings: List<Finding>,
    val source: Source,
    val scannedFiles: Int = 0,
    val scannerVersion: String? = null,
    /** Why the basic check was used instead of GitStrip (no scanner, timed out, error…). */
    val fallbackReason: String? = null,
    /** True when the basic check stopped at one of its limits before reading everything. */
    val incomplete: Boolean = false,
)
