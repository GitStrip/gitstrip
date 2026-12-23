package com.district5.gitstrip

import com.intellij.openapi.actionSystem.ActionUpdateThread
import com.intellij.openapi.actionSystem.AnAction
import com.intellij.openapi.actionSystem.AnActionEvent
import com.intellij.openapi.components.Service
import com.intellij.openapi.project.DumbAware
import com.intellij.openapi.project.Project
import com.intellij.openapi.ui.Messages
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** A coroutine scope that lives as long as the project, for checks started from the menu. */
@Service(Service.Level.PROJECT)
class GitStripScope(val scope: CoroutineScope) {
    companion object {
        fun of(project: Project): CoroutineScope = project.getService(GitStripScope::class.java).scope
    }
}

class CheckAgainAction : AnAction(), DumbAware {
    override fun getActionUpdateThread() = ActionUpdateThread.BGT

    override fun update(e: AnActionEvent) {
        e.presentation.isEnabled = e.project?.basePath != null
    }

    override fun actionPerformed(e: AnActionEvent) {
        val project = e.project ?: return
        GitStripScope.of(project).launch { GitStripChecker.check(project, userRequested = true) }
    }
}

class ShowResultsAction : AnAction(), DumbAware {
    override fun getActionUpdateThread() = ActionUpdateThread.BGT

    override fun update(e: AnActionEvent) {
        e.presentation.isEnabled = e.project?.basePath != null
    }

    override fun actionPerformed(e: AnActionEvent) {
        val project = e.project ?: return
        val last = GitStripProjectState.of(project).last
        if (last != null) DetailsDialog(project, last).show()
        else GitStripScope.of(project).launch { GitStripChecker.check(project, userRequested = true) }
    }
}

class ForgetKnownProjectsAction : AnAction(), DumbAware {
    override fun getActionUpdateThread() = ActionUpdateThread.BGT

    override fun actionPerformed(e: AnActionEvent) {
        val count = GitStripSettings.getInstance().state.knownProjects.size
        val answer = Messages.showYesNoDialog(e.project,
            "GitStrip will forget the $count project(s) you marked with \"I Know This Project\" and warn about them again.",
            "GitStrip: Forget Known Projects", "Forget Them", "Cancel", Messages.getQuestionIcon())
        if (answer == Messages.YES) GitStripSettings.getInstance().forgetAll()
    }
}
