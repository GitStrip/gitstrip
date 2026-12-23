package com.district5.gitstrip

import com.intellij.ide.impl.isTrusted
import com.intellij.openapi.project.Project

/**
 * Whether the IDE trusts the project (JetBrains' "Trust project?" / safe mode). Uses the public
 * `com.intellij.ide.impl.isTrusted(Project)` (marked experimental by JetBrains); if a future IDE removes it,
 * the plugin treats the trust state as unknown and gives the cautious advice.
 */
object TrustState {
    enum class Trust { TRUSTED, UNTRUSTED, UNKNOWN }

    fun of(project: Project): Trust = try {
        if (project.isTrusted()) Trust.TRUSTED else Trust.UNTRUSTED
    } catch (_: LinkageError) {
        Trust.UNKNOWN
    } catch (_: RuntimeException) {
        Trust.UNKNOWN
    }
}
