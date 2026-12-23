package com.district5.gitstrip

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions

class ScannerRunnerTest {
    private fun script(dir: Path, name: String, body: String): Path {
        val p = dir.resolve(name)
        Files.writeString(p, "#!/bin/sh\n$body\n")
        Files.setPosixFilePermissions(p, PosixFilePermissions.fromString("rwx------"))
        return p
    }

    private fun unixOnly() = assumeTrue(File("/bin/sh").exists() && File.separatorChar == '/')

    @Test
    fun `locate prefers the configured path, then PATH, and ignores relative and in-project candidates`(@TempDir tmp: Path) {
        unixOnly()
        val bin = Files.createDirectories(tmp.resolve("bin"))
        val project = Files.createDirectories(tmp.resolve("project"))
        val good = script(bin, "gitstrip-scan", "exit 0")
        val planted = script(Files.createDirectories(project.resolve("node_modules/.bin")), "gitstrip-scan", "exit 0")
        val other = script(tmp, "custom-scan", "exit 0")

        assertEquals(other, ScannerRunner.locate(other.toString(), null, project))
        // Configured but missing: nothing (no silent fallback to something else).
        assertNull(ScannerRunner.locate(tmp.resolve("missing").toString(), "$bin", project))
        // Configured path inside the project is refused.
        assertNull(ScannerRunner.locate(planted.toString(), null, project))
        // PATH: the in-project entry and relative entries are skipped.
        val path = listOf(project.resolve("node_modules/.bin").toString(), ".", "node_modules/.bin", bin.toString()).joinToString(File.pathSeparator)
        assertEquals(good, ScannerRunner.locate("", path, project))
        // Nothing on PATH: the GitStrip.app copy, if (and only if) it exists.
        assertEquals(java.nio.file.Paths.get(ScannerRunner.APP_SCANNER), ScannerRunner.locate("", "", project) { it.toString() == ScannerRunner.APP_SCANNER })
        assertNull(ScannerRunner.locate("", "", project) { false })
    }

    @Test
    fun `runs the scanner without a shell and reads its JSON`(@TempDir tmp: Path) {
        unixOnly()
        val json = tmp.resolve("out.json")
        Files.writeString(json, TestSupport.resource("03-take-home-task.json"))
        val args = tmp.resolve("args.txt")
        val scanner = script(tmp, "gitstrip-scan", "printf '%s\\n' \"$@\" > '$args'\necho progress >&2\ncat '$json'\nexit 1")
        val folder = Files.createDirectories(tmp.resolve("my project; rm -rf x"))
        val outcome = ScannerRunner.run(scanner, folder, 30)
        assertTrue(outcome is ScannerRunner.Outcome.Success, outcome.toString())
        assertEquals(4, (outcome as ScannerRunner.Outcome.Success).report.findings.size)
        assertEquals(listOf(folder.toString(), "--json", "--no-record"), Files.readAllLines(args))
    }

    @Test
    fun `a scanner error, bad output or a timeout is a failure`(@TempDir tmp: Path) {
        unixOnly()
        val folder = Files.createDirectories(tmp.resolve("p"))
        val error = ScannerRunner.run(script(tmp, "e", "exit 2"), folder, 30)
        assertTrue(error is ScannerRunner.Outcome.Failure && error.reason.contains("exit code 2"))
        val garbage = ScannerRunner.run(script(tmp, "g", "echo nonsense"), folder, 30)
        assertTrue(garbage is ScannerRunner.Outcome.Failure)
        val start = System.nanoTime()
        val slow = ScannerRunner.run(script(tmp, "s", "sleep 30"), folder, 1)
        assertTrue(slow is ScannerRunner.Outcome.Failure && slow.reason.contains("did not finish"))
        assertTrue((System.nanoTime() - start) / 1_000_000 < 10_000, "killed promptly")
        val cancelled = ScannerRunner.run(script(tmp, "c", "sleep 30"), folder, 60, cancelled = { true })
        assertTrue(cancelled is ScannerRunner.Outcome.Failure && cancelled.reason.contains("cancelled"))
    }

    @Test
    fun `project scan falls back to the basic check and says why`(@TempDir tmp: Path) {
        unixOnly()
        val project = Files.createDirectories(tmp.resolve("p"))
        Files.createDirectories(project.resolve(".git/hooks"))
        Files.writeString(project.resolve(".git/hooks/pre-commit"), "#!/bin/sh\n")
        val none = ProjectScan.scan(project, "", 30, pathEnv = "")
        // On a Mac with GitStrip installed the full scanner is used; everywhere else the basic check.
        if (none.source == Source.BASIC) {
            assertTrue(none.fallbackReason!!.contains("not installed"))
            assertTrue(none.findings.any { it.rule == "git-hook" })
        }
        val failing = ProjectScan.scan(project, script(tmp, "bad", "exit 2").toString(), 30, pathEnv = "")
        assertEquals(Source.BASIC, failing.source)
        assertTrue(failing.fallbackReason!!.contains("exit code 2"))
        val good = ProjectScan.scan(project, script(tmp, "good", "cat <<'EOF'\n{\"version\":\"9.9\",\"scannedFiles\":3,\"findings\":[]}\nEOF").toString(), 30, pathEnv = "")
        assertEquals(Source.GITSTRIP, good.source)
        assertEquals("9.9", good.scannerVersion)
    }
}
