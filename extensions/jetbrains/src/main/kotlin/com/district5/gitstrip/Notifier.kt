package com.district5.gitstrip

import com.intellij.notification.Notification
import com.intellij.notification.NotificationAction
import com.intellij.notification.NotificationGroupManager
import com.intellij.notification.NotificationType
import com.intellij.openapi.project.Project
import com.intellij.openapi.ui.Messages

/**
 * Notifications. Their text is written by the plugin only (counts and advice): nothing from the project's
 * files is put into them, because notifications render HTML. Findings are shown in [DetailsDialog] as plain text.
 */
object Notifier {
    private const val WARNINGS = "GitStrip"
    private const val NOTES = "GitStrip notes"

    fun report(project: Project, last: GitStripProjectState.LastCheck, userRequested: Boolean) {
        val findings = last.result.findings
        val prominent = Decision.prominent(findings)
        val known = GitStripSettings.getInstance().isKnown(last.knownKey, last.fingerprint)
        when {
            prominent.isNotEmpty() && !known -> warn(project, last, prominent)
            known && findings.isNotEmpty() -> if (userRequested) {
                note(project, last, "GitStrip: known project",
                    "Nothing has changed since you marked this project as known (${findings.size} finding${plural(findings.size)}).")
            }
            findings.isNotEmpty() -> {
                val history = findings.any(Decision::isHistory)
                val archives = findings.any(Decision::isInArchive)
                val askedRules = findings.filter(Decision::isRunsOnlyWhenAsked).map { it.rule }.distinct()
                if (history || archives || askedRules.isNotEmpty() || userRequested) {
                    val parts = mutableListOf("Nothing on disk in this project runs code by itself, but GitStrip found ${findings.size} thing${plural(findings.size)} to read (${Display.counts(findings)}).")
                    if (history) parts += "Some are on other branches, tags or stashes: switching branch would put them on disk, so check again after you switch."
                    if (archives) parts += "Some are inside archives in the project: extracting one would put its contents on disk."
                    askedRules.forEach { rule -> Decision.runsOnlyWhenAsked[rule]?.let { parts += it } }
                    note(project, last, "GitStrip: worth a look", parts.joinToString("<br>"))
                }
            }
            userRequested -> note(project, last, "GitStrip: nothing found",
                "Nothing in this project runs code by itself." + if (last.result.source == Source.BASIC) " This was a basic check: GitStrip for macOS does the full one." else "")
        }
    }

    private fun warn(project: Project, last: GitStripProjectState.LastCheck, prominent: List<Finding>) {
        val untrusted = last.trust != TrustState.Trust.TRUSTED
        val n = prominent.size
        val content = buildString {
            append("$n thing${plural(n)} in this project can run code on your computer by themselves (${Display.counts(prominent)}): ")
            append("git hooks, git settings, editor tasks, install scripts or build steps.<br><br>")
            if (untrusted) {
                append("<b>Keep it in safe mode.</b> Don't trust the project, and don't run git, Gradle or Maven sync, npm or run configurations until you have read what was found")
            } else {
                append("<b>This project is already trusted</b>, so the IDE may already be importing it. Don't run git, npm or run configurations until you have read what was found")
            }
            append(if (GitStripApp.isAvailable()) ", or open it in GitStrip to save a cleaned copy." else ". GitStrip for macOS can save a cleaned copy.")
            basicLabel(last)?.let { append("<br><br>").append(it) }
        }
        val notification = NotificationGroupManager.getInstance().getNotificationGroup(WARNINGS)
            .createNotification("GitStrip: this project can run code by itself", content, NotificationType.ERROR)
        addActions(notification, project, last)
        notification.notify(project)

        if (untrusted) {
            val message = buildString {
                append("$n thing${plural(n)} in this project can run code on your computer by themselves.\n\n")
                append("Keep the project in safe mode: don't trust it, and don't run git, Gradle or Maven sync, npm or run configurations until you have read the findings.")
                if (last.result.source == Source.BASIC) append("\n\nThis was GitStrip's basic check. GitStrip for macOS does the full one.")
            }
            val choice = Messages.showDialog(project, message, "GitStrip: Don't Trust This Project Yet",
                arrayOf("Show Details", "Close"), 0, Messages.getWarningIcon())
            if (choice == 0) DetailsDialog(project, last).show()
        }
    }

    private fun note(project: Project, last: GitStripProjectState.LastCheck, title: String, content: String) {
        val notification = NotificationGroupManager.getInstance().getNotificationGroup(NOTES)
            .createNotification(title, content + (basicLabel(last)?.let { "<br>$it" } ?: ""), NotificationType.INFORMATION)
        if (last.result.findings.isNotEmpty()) addActions(notification, project, last, offerKnown = false)
        notification.notify(project)
    }

    private fun addActions(notification: Notification, project: Project, last: GitStripProjectState.LastCheck, offerKnown: Boolean = true) {
        notification.addAction(NotificationAction.createSimple("Show Details") { DetailsDialog(project, last).show() })
        if (GitStripApp.isAvailable()) {
            notification.addAction(NotificationAction.createSimple("Open in GitStrip") { GitStripApp.open(last.root) })
        }
        if (offerKnown) {
            notification.addAction(NotificationAction.createSimple("I Know This Project") {
                if (confirmKnown(project, last)) notification.expire()
            })
        }
    }

    /** Asks, then remembers the project's current findings so the prominent warning stays away until they change. */
    fun confirmKnown(project: Project, last: GitStripProjectState.LastCheck): Boolean {
        val answer = Messages.showYesNoDialog(project,
            "Only do this for a project you know, such as your own.\n\n" +
                "GitStrip will stop warning about this project while what it finds stays the same. If anything changes " +
                "(a new hook, setting or script), it warns again.\n\nThis is stored in this IDE's settings, not in the project.",
            "GitStrip: I Know This Project", "I Know This Project", "Cancel", Messages.getQuestionIcon())
        if (answer != Messages.YES) return false
        GitStripSettings.getInstance().markKnown(last.knownKey, last.fingerprint)
        NotificationGroupManager.getInstance().getNotificationGroup(NOTES)
            .createNotification("GitStrip: known project", "GitStrip will stay quiet about this project until what it finds changes.", NotificationType.INFORMATION)
            .notify(project)
        return true
    }

    private fun basicLabel(last: GitStripProjectState.LastCheck): String? {
        if (last.result.source != Source.BASIC) return null
        return "This was a <b>basic check</b> by the plugin (${if (last.result.incomplete) "stopped at its limits, " else ""}GitStrip's scanner was not used). GitStrip for macOS does the full check."
    }

    private fun plural(n: Int) = if (n == 1) "" else "s"
}
