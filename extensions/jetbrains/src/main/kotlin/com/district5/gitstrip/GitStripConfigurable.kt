package com.district5.gitstrip

import com.intellij.openapi.options.BoundConfigurable
import com.intellij.openapi.ui.DialogPanel
import com.intellij.ui.dsl.builder.AlignX
import com.intellij.ui.dsl.builder.bindIntText
import com.intellij.ui.dsl.builder.bindText
import com.intellij.ui.dsl.builder.panel

/** Settings ▸ Tools ▸ GitStrip. Stored for this IDE only (gitstrip.xml), never in a project. */
class GitStripConfigurable : BoundConfigurable("GitStrip") {
    override fun createPanel(): DialogPanel {
        val settings = GitStripSettings.getInstance().state
        return panel {
            row("Scanner path:") {
                textField()
                    .bindText(settings::scannerPath)
                    .align(AlignX.FILL)
                    .comment("Leave empty to use gitstrip-scan on PATH, then ${ScannerRunner.APP_SCANNER}. A scanner inside the project being checked is never used.")
            }
            row("Time limit (seconds):") {
                intTextField(5..3600).bindIntText(settings::timeoutSeconds)
                    .comment("If GitStrip's scanner takes longer, it is stopped and the plugin's basic check is used instead.")
            }
            row {
                comment(
                    "These settings, and the projects you marked with \"I Know This Project\", are stored in this IDE's " +
                        "settings only, never in a project, so a project cannot silence GitStrip. The plugin sends nothing anywhere: " +
                        "no telemetry, no network."
                )
            }
        }
    }
}
