package com.district5.gitstrip

/**
 * Reads a git config file the way git does (sections on the same line as settings, `[section "sub"]`,
 * the old `[section.sub]`, quotes, escapes, comments, backslash continuation lines, keys without `=`,
 * a byte-order mark) and picks out the settings that make git run a program.
 */
object GitConfigParser {
    data class Entry(
        /** `section.name` or `section.subsection.name`, with section and name lower-cased as git does. */
        val key: String,
        val value: String,
        /** 1-based line the setting starts on. */
        val line: Int,
    )

    data class Risky(val entry: Entry, val reason: String)

    fun parse(text: String): List<Entry> {
        val s = text.removePrefix("\uFEFF")
        val out = ArrayList<Entry>()
        var i = 0
        var line = 1
        var section = ""

        fun peek(): Char? = if (i < s.length) s[i] else null

        fun skipToEndOfLine() {
            while (i < s.length && s[i] != '\n') i++
        }

        while (i < s.length) {
            val c = s[i]
            when {
                c == '\n' -> { line++; i++ }
                c == ' ' || c == '\t' || c == '\r' -> i++
                c == '#' || c == ';' -> skipToEndOfLine()
                c == '[' -> {
                    i++
                    val name = StringBuilder()
                    while (i < s.length && s[i] != ']' && s[i] != '"' && s[i] != '\n' && s[i] != ' ' && s[i] != '\t') name.append(s[i++])
                    var sub: String? = null
                    while (i < s.length && (s[i] == ' ' || s[i] == '\t')) i++
                    if (peek() == '"') {
                        i++
                        val sb = StringBuilder()
                        while (i < s.length && s[i] != '"' && s[i] != '\n') {
                            if (s[i] == '\\' && i + 1 < s.length && s[i + 1] != '\n') i++
                            sb.append(s[i++])
                        }
                        if (peek() == '"') i++
                        sub = sb.toString()
                    }
                    while (i < s.length && s[i] != ']' && s[i] != '\n') i++
                    if (peek() == ']') i++
                    val raw = name.toString()
                    section = if (sub != null) {
                        raw.lowercase() + "." + sub
                    } else {
                        // [section.sub] is the old form: git lower-cases the whole thing.
                        raw.lowercase()
                    }
                }
                c.isLetter() -> {
                    val startLine = line
                    val key = StringBuilder()
                    while (i < s.length && (s[i].isLetterOrDigit() || s[i] == '-')) key.append(s[i++])
                    while (i < s.length && (s[i] == ' ' || s[i] == '\t')) i++
                    val value: String
                    if (peek() == '=') {
                        i++
                        val v = StringBuilder()
                        var quoted = false
                        var pendingSpace = StringBuilder()
                        // Skip leading space.
                        while (i < s.length && (s[i] == ' ' || s[i] == '\t')) i++
                        loop@ while (i < s.length) {
                            val ch = s[i]
                            when {
                                ch == '\n' -> break@loop
                                ch == '\r' && (i + 1 >= s.length || s[i + 1] == '\n') -> { i++ }
                                !quoted && (ch == '#' || ch == ';') -> { skipToEndOfLine(); break@loop }
                                ch == '"' -> { v.append(pendingSpace); pendingSpace = StringBuilder(); quoted = !quoted; i++ }
                                ch == '\\' -> {
                                    i++
                                    if (i >= s.length) break@loop
                                    val e = s[i]
                                    v.append(pendingSpace); pendingSpace = StringBuilder()
                                    when (e) {
                                        '\n' -> { line++ } // continuation line
                                        '\r' -> { if (i + 1 < s.length && s[i + 1] == '\n') { i++; line++ } }
                                        'n' -> v.append('\n')
                                        't' -> v.append('\t')
                                        'b' -> if (v.isNotEmpty()) v.setLength(v.length - 1)
                                        else -> v.append(e)
                                    }
                                    i++
                                }
                                (ch == ' ' || ch == '\t') && !quoted -> { pendingSpace.append(ch); i++ }
                                else -> { v.append(pendingSpace); pendingSpace = StringBuilder(); v.append(ch); i++ }
                            }
                        }
                        value = v.toString()
                    } else {
                        // A key without '=' is a boolean true.
                        if (peek() == '#' || peek() == ';') skipToEndOfLine()
                        value = "true"
                    }
                    if (section.isNotEmpty()) out.add(Entry("$section.${key.toString().lowercase()}", value, startLine))
                }
                else -> skipToEndOfLine()
            }
        }
        return out
    }

    private val booleanWords = setOf("", "true", "false", "yes", "no", "on", "off", "1", "0")

    /** The settings in [entries] that make git run a program, with why. */
    fun risky(entries: List<Entry>): List<Risky> = entries.mapNotNull { e -> reason(e)?.let { Risky(e, it) } }

    fun reason(e: Entry): String? {
        val key = e.key
        val parts = key.split('.')
        val section = parts.first()
        val name = parts.last()
        val hasSub = parts.size >= 3
        return when {
            key == "core.hookspath" -> "points git at a different hooks folder, whose files run on commit, checkout, merge…"
            key == "core.fsmonitor" -> if (e.value.trim().lowercase() in booleanWords) null else "runs a program on almost every git command (git status included)"
            key == "core.sshcommand" -> "runs a program instead of ssh on fetch, pull and push"
            key == "core.pager" -> "runs a program to page git's output (git log, git diff…)"
            key == "core.editor" -> "runs a program whenever git opens an editor"
            key == "core.askpass" -> "runs a program when git asks for a password"
            key == "core.gitproxy" -> "runs a program to connect for git:// remotes"
            key == "core.alternaterefscommand" -> "runs a program when git looks for objects"
            key == "sequence.editor" -> "runs a program during interactive rebase"
            key == "diff.external" -> "runs a program on git diff"
            key == "gpg.program" || (section == "gpg" && name == "program") -> "runs a program to sign or verify commits and tags"
            key == "uploadpack.packobjectshook" -> "runs a program when the repository is fetched from"
            section == "credential" && name == "helper" -> "runs a program whenever git needs credentials"
            section == "include" && name == "path" -> "pulls in another config file, which can hold any of these settings"
            section == "includeif" && name == "path" -> "pulls in another config file, which can hold any of these settings"
            section == "alias" && e.value.trimStart().startsWith("!") -> "an alias that runs a shell command"
            section == "filter" && hasSub && name in setOf("clean", "smudge", "process") -> "runs a program on checkout, add or status for matching files"
            section == "diff" && hasSub && name in setOf("textconv", "command") -> "runs a program on git diff or git log -p"
            section == "merge" && hasSub && name == "driver" -> "runs a program on merge"
            section == "remote" && hasSub && name in setOf("uploadpack", "receivepack") -> "runs a program on fetch or push"
            section == "pager" && !hasSub && e.value.trim().lowercase() !in booleanWords -> "runs a program to page that command's output"
            else -> null
        }
    }
}
