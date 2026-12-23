package com.district5.gitstrip

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.util.concurrent.TimeUnit

/** Finds and runs GitStrip's `gitstrip-scan`. Pure JVM code: no IDE classes, so it can be unit-tested. */
object ScannerRunner {
    const val APP_SCANNER = "/Applications/GitStrip.app/Contents/MacOS/gitstrip-scan"
    const val APP_BUNDLE = "/Applications/GitStrip.app"

    sealed class Outcome {
        data class Success(val report: ReportParser.Report) : Outcome()
        data class Failure(val reason: String) : Outcome()
    }

    /**
     * Where the scanner is. A configured path wins (it must be absolute and executable, or nothing is used);
     * otherwise `gitstrip-scan` on PATH, then the copy inside GitStrip.app.
     *
     * Relative PATH entries (`.`, `node_modules/.bin`…) are ignored, and so is any candidate inside the project:
     * a project must never be able to supply its own "scanner".
     */
    fun locate(
        configured: String,
        pathEnv: String?,
        project: Path?,
        isExecutable: (Path) -> Boolean = { Files.isRegularFile(it) && Files.isExecutable(it) },
    ): Path? {
        fun ok(p: Path): Boolean {
            if (!p.isAbsolute) return false
            val real = runCatching { p.toRealPath() }.getOrElse { p.normalize() }
            if (project != null) {
                val projectReal = runCatching { project.toRealPath() }.getOrElse { project.toAbsolutePath().normalize() }
                if (real.startsWith(projectReal) || p.normalize().startsWith(projectReal)) return false
            }
            return isExecutable(p)
        }
        val trimmed = configured.trim()
        if (trimmed.isNotEmpty()) {
            val p = runCatching { Paths.get(trimmed) }.getOrNull() ?: return null
            return p.takeIf(::ok)
        }
        pathEnv.orEmpty().split(File.pathSeparatorChar).filter { it.isNotBlank() }.forEach { dir ->
            val candidate = runCatching { Paths.get(dir, "gitstrip-scan") }.getOrNull() ?: return@forEach
            if (candidate.isAbsolute && ok(candidate)) return candidate
        }
        return Paths.get(APP_SCANNER).takeIf(::ok)
    }

    /**
     * Runs `<scanner> <folder> --json --no-record` directly (never through a shell), from the user's home
     * folder, with the scanner's progress output discarded. Kills it (and anything it started) on timeout or
     * when [cancelled] turns true.
     */
    fun run(
        scanner: Path,
        folder: Path,
        timeoutSeconds: Int,
        cancelled: () -> Boolean = { false },
        maxOutputBytes: Int = 64 * 1024 * 1024,
    ): Outcome {
        val process = try {
            ProcessBuilder(scanner.toString(), folder.toString(), "--json", "--no-record")
                .directory(File(System.getProperty("user.home")))
                .redirectInput(ProcessBuilder.Redirect.from(File(if (File.separatorChar == '\\') "NUL" else "/dev/null")))
                .redirectError(ProcessBuilder.Redirect.DISCARD)
                .start()
        } catch (e: Exception) {
            return Outcome.Failure("GitStrip's scanner could not be started (${e.message})")
        }
        val out = ByteArrayOutputStream()
        var tooBig = false
        val reader = Thread({
            try {
                process.inputStream.use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        if (out.size() + n > maxOutputBytes) { tooBig = true; continue }
                        synchronized(out) { out.write(buf, 0, n) }
                    }
                }
            } catch (_: Exception) {
            }
        }, "GitStrip scanner output").apply { isDaemon = true; start() }

        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeoutSeconds.coerceAtLeast(1).toLong())
        while (!process.waitFor(200, TimeUnit.MILLISECONDS)) {
            if (cancelled() || System.nanoTime() > deadline) {
                kill(process)
                return Outcome.Failure(if (cancelled()) "the check was cancelled" else "GitStrip's scanner did not finish within $timeoutSeconds seconds")
            }
        }
        reader.join(5_000)
        val exit = process.exitValue()
        if (exit != 0 && exit != 1) return Outcome.Failure("GitStrip's scanner stopped with an error (exit code $exit)")
        if (tooBig) return Outcome.Failure("GitStrip's scanner printed more than the plugin reads")
        val text = synchronized(out) { out.toString(Charsets.UTF_8) }
        return try {
            Outcome.Success(ReportParser.parse(text))
        } catch (e: Exception) {
            Outcome.Failure("GitStrip's scanner output could not be read (${e.message})")
        }
    }

    private fun kill(process: Process) {
        runCatching { process.descendants().forEach { it.destroyForcibly() } }
        process.destroyForcibly()
        runCatching { process.waitFor(2, TimeUnit.SECONDS) }
    }
}
