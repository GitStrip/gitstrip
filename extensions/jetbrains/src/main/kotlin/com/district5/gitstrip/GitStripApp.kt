package com.district5.gitstrip

import com.intellij.openapi.application.ApplicationManager
import com.intellij.openapi.util.SystemInfo
import java.io.File
import java.nio.file.Path

/** GitStrip for macOS, when it is installed. */
object GitStripApp {
    fun isAvailable(): Boolean = SystemInfo.isMac && File(ScannerRunner.APP_BUNDLE).isDirectory

    /** `open -a GitStrip <folder>`: GitStrip checks it and can save a cleaned copy. Never through a shell. */
    fun open(folder: Path) {
        if (!isAvailable()) return
        ApplicationManager.getApplication().executeOnPooledThread {
            runCatching {
                ProcessBuilder("/usr/bin/open", "-a", ScannerRunner.APP_BUNDLE, folder.toString())
                    .redirectErrorStream(true)
                    .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                    .start()
            }
        }
    }
}
