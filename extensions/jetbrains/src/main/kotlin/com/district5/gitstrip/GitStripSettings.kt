package com.district5.gitstrip

import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.components.PersistentStateComponent
import com.intellij.openapi.components.RoamingType
import com.intellij.openapi.components.Service
import com.intellij.openapi.components.State
import com.intellij.openapi.components.Storage

/**
 * All of the plugin's settings. Application level only, stored in the IDE's own options folder
 * (`gitstrip.xml`), never in a project and never roamed: nothing inside a project can silence the plugin or
 * point it at a different "scanner".
 */
@Service(Service.Level.APP)
@State(name = "GitStripSettings", storages = [Storage(value = "gitstrip.xml", roamingType = RoamingType.DISABLED)])
class GitStripSettings : PersistentStateComponent<GitStripSettings.Settings> {
    class Settings {
        /** Empty: `gitstrip-scan` on PATH, then the one inside /Applications/GitStrip.app. */
        var scannerPath: String = ""
        var timeoutSeconds: Int = 120

        /** "I Know This Project": `<source>|<canonical path>` → fingerprint of the findings at the time. */
        var knownProjects: MutableMap<String, String> = LinkedHashMap()
    }

    private var settings = Settings()

    override fun getState(): Settings = settings

    override fun loadState(state: Settings) {
        settings = state
    }

    @Synchronized
    fun markKnown(key: String, fingerprint: String) {
        settings.knownProjects = LinkedHashMap(settings.knownProjects).apply { put(key, fingerprint) }
    }

    @Synchronized
    fun isKnown(key: String, fingerprint: String): Boolean = settings.knownProjects[key] == fingerprint

    @Synchronized
    fun forgetAll() {
        settings.knownProjects = LinkedHashMap()
    }

    companion object {
        fun getInstance(): GitStripSettings = ApplicationManager.getApplication().getService(GitStripSettings::class.java)
    }
}
