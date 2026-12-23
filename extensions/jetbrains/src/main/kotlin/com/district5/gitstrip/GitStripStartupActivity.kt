package com.district5.gitstrip

import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.project.Project
import com.intellij.openapi.startup.ProjectActivity

/**
 * Checks every project as it opens. JetBrains asks "Trust project?" before this runs for a project it has not
 * seen; a project opened in safe mode is still checked, and the warning says to keep it there.
 */
class GitStripStartupActivity : ProjectActivity {
    override suspend fun execute(project: Project) {
        val app = ApplicationManager.getApplication()
        if (app.isUnitTestMode || app.isHeadlessEnvironment) return
        GitStripChecker.check(project, userRequested = false)
    }
}
