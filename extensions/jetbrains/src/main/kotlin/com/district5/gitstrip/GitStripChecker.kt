package com.district5.gitstrip

import com.intellij.openapi.application.EDT
import com.intellij.openapi.diagnostic.logger
import com.intellij.openapi.project.Project
import com.intellij.platform.ide.progress.withBackgroundProgress
import com.intellij.util.EnvironmentUtil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import java.nio.file.Path
import java.nio.file.Paths
import kotlin.coroutines.coroutineContext

/** Checks a project and tells the user what was found. */
object GitStripChecker {
    private val log = logger<GitStripChecker>()

    suspend fun check(project: Project, userRequested: Boolean) {
        if (project.isDisposed || project.isDefault) return
        val base = project.basePath ?: return
        val state = GitStripProjectState.of(project)
        if (!state.running.compareAndSet(false, true)) return
        try {
            val root: Path = Paths.get(base)
            val canonical = runCatching { root.toRealPath().toString() }.getOrElse { root.toAbsolutePath().normalize().toString() }
            val settings = GitStripSettings.getInstance().state
            val job = coroutineContext.job
            val result = withBackgroundProgress(project, "GitStrip: checking this project", cancellable = true) {
                withContext(Dispatchers.IO) {
                    ProjectScan.scan(
                        root = root,
                        configuredScanner = settings.scannerPath,
                        timeoutSeconds = settings.timeoutSeconds.coerceIn(5, 3600),
                        pathEnv = EnvironmentUtil.getValue("PATH") ?: System.getenv("PATH"),
                        cancelled = { job.isCancelled || project.isDisposed },
                    )
                }
            }
            if (project.isDisposed) return
            result.fallbackReason?.let { log.info("GitStrip used the basic check for $canonical: $it") }
            val last = GitStripProjectState.LastCheck(
                result = result,
                root = root,
                knownKey = Decision.knownKey(canonical, result.source),
                fingerprint = Decision.fingerprint(result.findings),
                trust = TrustState.of(project),
            )
            state.last = last
            withContext(Dispatchers.EDT) {
                if (!project.isDisposed) Notifier.report(project, last, userRequested)
            }
        } finally {
            state.running.set(false)
        }
    }
}
