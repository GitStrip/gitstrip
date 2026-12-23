package com.district5.gitstrip

/** Reads the JSON that `gitstrip-scan --json` prints (schema 1, see GitStrip's JSONReport.swift). */
object ReportParser {
    class Report(val findings: List<Finding>, val scannedFiles: Int, val version: String?)

    fun parse(json: String): Report {
        val root = MiniJson.parse(json) as? Map<*, *> ?: throw MiniJson.ParseException("The scanner's output is not a JSON object")
        val items = root["findings"] as? List<*> ?: throw MiniJson.ParseException("The scanner's output has no findings list")
        val findings = items.mapNotNull { it as? Map<*, *> }.map { item ->
            Finding(
                rule = item.str("rule"),
                title = item.str("title"),
                kind = item.str("kind"),
                risk = item.str("risk").ifEmpty { "info" },
                action = item.str("action").ifEmpty { "warn" },
                path = item.str("path"),
                container = item.str("container"),
                name = item.str("name"),
                trigger = item.str("trigger"),
                summary = item.str("summary"),
                indicators = (item["indicators"] as? List<*>).orEmpty().mapNotNull { it as? Map<*, *> }.map { s ->
                    Indicator(
                        rule = s.str("rule"),
                        title = s.str("title"),
                        risk = s.str("risk"),
                        lines = (s["lines"] as? List<*>).orEmpty().mapNotNull { (it as? Double)?.toInt() },
                    )
                },
                excerpt = item["excerpt"] as? String,
            )
        }
        return Report(findings, (root["scannedFiles"] as? Double)?.toInt() ?: 0, root["version"] as? String)
    }

    private fun Map<*, *>.str(key: String): String = this[key] as? String ?: ""
}
