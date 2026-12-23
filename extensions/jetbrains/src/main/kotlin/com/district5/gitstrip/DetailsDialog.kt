package com.district5.gitstrip

import com.intellij.openapi.project.Project
import com.intellij.openapi.ui.DialogWrapper
import com.intellij.ui.JBSplitter
import com.intellij.ui.components.JBList
import com.intellij.ui.components.JBScrollPane
import com.intellij.util.ui.JBUI
import java.awt.BorderLayout
import java.awt.Component
import java.awt.Dimension
import java.awt.Font
import java.awt.event.ActionEvent
import javax.swing.AbstractAction
import javax.swing.Action
import javax.swing.DefaultListCellRenderer
import javax.swing.DefaultListModel
import javax.swing.JComponent
import javax.swing.JLabel
import javax.swing.JList
import javax.swing.JPanel
import javax.swing.JTextArea
import javax.swing.ListSelectionModel

/**
 * Read-only list of findings, most serious first, with the selected one's details on the right. All of it is
 * plain text in plain Swing components with HTML rendering switched off: nothing from the project is
 * interpreted, run or rendered.
 */
class DetailsDialog(private val project: Project, private val last: GitStripProjectState.LastCheck) : DialogWrapper(project, true) {
    private val findings = Decision.sorted(last.result.findings)

    init {
        title = "GitStrip: What This Project Runs by Itself"
        setOKButtonText("Close")
        init()
    }

    override fun createCenterPanel(): JComponent {
        val header = plainText(headerText(), wrap = true).apply {
            border = JBUI.Borders.emptyBottom(8)
            isOpaque = false
        }

        val model = DefaultListModel<Finding>().apply { findings.forEach(::addElement) }
        val list = JBList(model).apply {
            selectionMode = ListSelectionModel.SINGLE_SELECTION
            cellRenderer = object : DefaultListCellRenderer() {
                override fun getListCellRendererComponent(list: JList<*>?, value: Any?, index: Int, isSelected: Boolean, cellHasFocus: Boolean): Component {
                    val label = super.getListCellRendererComponent(list, "", index, isSelected, cellHasFocus) as JLabel
                    label.putClientProperty("html.disable", true)
                    label.text = (value as? Finding)?.let { Display.listLabel(it, last.rootName) } ?: ""
                    return label
                }
            }
        }
        val details = plainText("", wrap = false).apply { font = Font(Font.MONOSPACED, Font.PLAIN, font.size) }
        list.addListSelectionListener {
            val f = list.selectedValue
            details.text = if (f == null) "" else Display.details(f, last.rootName)
            details.caretPosition = 0
        }
        if (findings.isNotEmpty()) list.selectedIndex = 0

        val splitter = JBSplitter(false, 0.4f).apply {
            firstComponent = JBScrollPane(list)
            secondComponent = JBScrollPane(details)
        }
        return JPanel(BorderLayout()).apply {
            preferredSize = Dimension(JBUI.scale(1000), JBUI.scale(620))
            add(header, BorderLayout.NORTH)
            add(splitter, BorderLayout.CENTER)
        }
    }

    override fun createActions(): Array<Action> {
        val actions = mutableListOf<Action>()
        if (GitStripApp.isAvailable()) {
            actions += object : AbstractAction("Open in GitStrip") {
                override fun actionPerformed(e: ActionEvent?) = GitStripApp.open(last.root)
            }
        }
        if (findings.isNotEmpty() && !GitStripSettings.getInstance().isKnown(last.knownKey, last.fingerprint)) {
            actions += object : AbstractAction("I Know This Project") {
                override fun actionPerformed(e: ActionEvent?) {
                    if (Notifier.confirmKnown(project, last)) isEnabled = false
                }
            }
        }
        actions += okAction
        return actions.toTypedArray()
    }

    private fun headerText(): String {
        val r = last.result
        val prominent = Decision.prominent(r.findings)
        return buildString {
            append(
                if (r.source == Source.GITSTRIP) "Checked by GitStrip's scanner${r.scannerVersion?.let { " $it" } ?: ""}."
                else "Basic check by the plugin (${r.fallbackReason ?: "GitStrip's scanner was not used"}). GitStrip for macOS does the full check."
            )
            if (r.incomplete) append(" The basic check stopped at its limits, so it did not read everything.")
            append("\n")
            append(
                when {
                    r.findings.isEmpty() -> "Nothing found that runs code by itself."
                    prominent.isEmpty() -> "${r.findings.size} finding(s), none on disk that run by themselves (${Display.counts(r.findings)})."
                    else -> "${prominent.size} thing(s) on disk can run code by themselves (${r.findings.size} finding(s) in all: ${Display.counts(r.findings)})."
                }
            )
            if (prominent.isNotEmpty()) {
                append(
                    if (last.trust == TrustState.Trust.TRUSTED) "\nThis project is trusted: don't run git, npm or run configurations until you have read these."
                    else "\nKeep the project in safe mode: don't trust it, and don't run git, Gradle or Maven sync, npm or run configurations until you have read these."
                )
            }
            append("\nNothing is deleted by this plugin. To clean the project, open it in GitStrip, which saves a cleaned copy.")
        }
    }

    private fun plainText(text: String, wrap: Boolean) = JTextArea(text).apply {
        isEditable = false
        lineWrap = wrap
        wrapStyleWord = wrap
        border = JBUI.Borders.empty(4)
    }
}
