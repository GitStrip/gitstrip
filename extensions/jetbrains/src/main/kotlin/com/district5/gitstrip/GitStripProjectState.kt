package com.district5.gitstrip

import com.intellij.openapi.components.Service
import com.intellij.openapi.project.Project
import java.nio.file.Path
import java.util.concurrent.atomic.AtomicBoolean

/** The last check of a project, kept in memory only (never written into the project). */
@Service(Service.Level.PROJECT)
class GitStripProjectState {
    data class LastCheck(
        val result: ScanResult,
        val root: Path,
        val knownKey: String,
        val fingerprint: String,
        val trust: TrustState.Trust,
    ) {
        val rootName: String get() = root.fileName?.toString().orEmpty()
    }

    @Volatile
    var last: LastCheck? = null

    val running = AtomicBoolean(false)

    companion object {
        fun of(project: Project): GitStripProjectState = project.getService(GitStripProjectState::class.java)
    }
}
