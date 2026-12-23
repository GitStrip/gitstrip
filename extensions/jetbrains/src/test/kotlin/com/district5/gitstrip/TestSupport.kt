package com.district5.gitstrip

import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths

object TestSupport {
    fun resource(name: String): String =
        TestSupport::class.java.getResourceAsStream("/scanner/$name")!!.use { it.readBytes().toString(Charsets.UTF_8) }

    /** Extracted copies of GitStrip's harmless fixtures (read only), passed in by the build; null when absent. */
    fun fixture(name: String): Path? {
        val base = System.getProperty("gitstrip.fixtures") ?: return null
        val dir = Paths.get(base, name)
        if (!Files.isDirectory(dir)) return null
        // Each fixture zip holds one top folder: the project.
        return Files.list(dir).use { s -> s.filter { Files.isDirectory(it) }.findFirst().orElse(null) }
    }

    fun finding(rule: String = "r", path: String = "p", risk: String = "high", action: String = "remove", kind: String = "toolConfig", container: String = "") =
        Finding(rule, "title", kind, risk, action, path, container, path.substringAfterLast('/'), "trigger", "summary")
}
