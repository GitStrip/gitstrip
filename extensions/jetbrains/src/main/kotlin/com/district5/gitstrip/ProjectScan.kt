package com.district5.gitstrip

import java.nio.file.Path

/** Runs GitStrip's scanner on a project and falls back to the basic check. Pure JVM code. */
object ProjectScan {
    fun scan(
        root: Path,
        configuredScanner: String,
        timeoutSeconds: Int,
        pathEnv: String?,
        cancelled: () -> Boolean = { false },
        basicLimits: BasicCheck.Limits = BasicCheck.Limits(),
    ): ScanResult {
        val scanner = ScannerRunner.locate(configuredScanner, pathEnv, root)
        val reason = if (scanner == null) {
            if (configuredScanner.isBlank()) "GitStrip is not installed (no gitstrip-scan on PATH or in /Applications/GitStrip.app)"
            else "the scanner set in Settings ▸ Tools ▸ GitStrip was not found, cannot be run, or is inside the project"
        } else {
            when (val outcome = ScannerRunner.run(scanner, root, timeoutSeconds, cancelled)) {
                is ScannerRunner.Outcome.Success -> return ScanResult(
                    findings = outcome.report.findings,
                    source = Source.GITSTRIP,
                    scannedFiles = outcome.report.scannedFiles,
                    scannerVersion = outcome.report.version,
                )
                is ScannerRunner.Outcome.Failure -> outcome.reason
            }
        }
        return BasicCheck(root, basicLimits).run().copy(fallbackReason = reason)
    }
}
