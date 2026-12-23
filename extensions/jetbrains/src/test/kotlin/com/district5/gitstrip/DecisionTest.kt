package com.district5.gitstrip

import com.district5.gitstrip.TestSupport.finding
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class DecisionTest {
    @Test
    fun `on-disk findings that GitStrip removes or that are high or critical are prominent`() {
        assertTrue(Decision.isProminent(finding(risk = "info", action = "remove")))
        assertTrue(Decision.isProminent(finding(risk = "high", action = "warn")))
        assertTrue(Decision.isProminent(finding(risk = "critical", action = "warn")))
        assertFalse(Decision.isProminent(finding(risk = "caution", action = "warn")))
    }

    @Test
    fun `archive and history findings are never prominent`() {
        assertFalse(Decision.isProminent(finding(risk = "critical", container = "task.zip")))
        assertFalse(Decision.isProminent(finding(risk = "critical", kind = "gitHistory")))
    }

    @Test
    fun `dev containers and bundled node_modules are never prominent`() {
        assertFalse(Decision.isProminent(finding(rule = "devcontainer", risk = "high", action = "remove")))
        assertFalse(Decision.isProminent(finding(rule = "node-modules", risk = "critical", action = "remove")))
        assertTrue(Decision.isRunsOnlyWhenAsked(finding(rule = "devcontainer")))
        assertFalse(Decision.isRunsOnlyWhenAsked(finding(rule = "devcontainer", container = "a.zip")))
        val f12 = ReportParser.parse(TestSupport.resource("12-editor-ai-and-tool-configs.json")).findings
        val prominent = Decision.prominent(f12)
        assertEquals(14, prominent.size)
        assertFalse(prominent.any { it.rule == "devcontainer" || it.rule == "node-modules" })
        assertEquals(setOf("devcontainer", "node-modules"), Decision.quiet(f12).map { it.rule }.toSet())
    }

    @Test
    fun `the fixtures give the expected decision`() {
        val f03 = ReportParser.parse(TestSupport.resource("03-take-home-task.json")).findings
        assertEquals(4, Decision.prominent(f03).size)
        val f19 = ReportParser.parse(TestSupport.resource("19-editor-builds-and-environments.json")).findings
        assertEquals(4, Decision.prominent(f19).size) // the two caution "warn" build files stay quiet
        assertTrue(Decision.prominent(ReportParser.parse(TestSupport.resource("01-clean-project.json")).findings).isEmpty())
    }

    @Test
    fun `fingerprint ignores order and changes when findings change`() {
        val a = finding(rule = "git-hook", path = ".git/hooks/pre-commit", risk = "critical")
        val b = finding(rule = "vscode", path = ".vscode", risk = "high")
        assertEquals(Decision.fingerprint(listOf(a, b)), Decision.fingerprint(listOf(b, a)))
        assertNotEquals(Decision.fingerprint(listOf(a)), Decision.fingerprint(listOf(a, b)))
        assertNotEquals(Decision.fingerprint(listOf(a)), Decision.fingerprint(listOf(a.copy(risk = "high"))))
        // Only rule, path and risk count: a reworded summary does not re-warn.
        assertEquals(Decision.fingerprint(listOf(a)), Decision.fingerprint(listOf(a.copy(summary = "other"))))
        assertEquals(64, Decision.fingerprint(emptyList()).length)
    }

    @Test
    fun `known keys separate the full and basic checks`() {
        assertNotEquals(Decision.knownKey("/p", Source.GITSTRIP), Decision.knownKey("/p", Source.BASIC))
    }

    @Test
    fun `sorted puts the most serious first`() {
        val sorted = Decision.sorted(listOf(finding(risk = "info"), finding(risk = "critical"), finding(risk = "caution")))
        assertEquals(listOf("critical", "caution", "info"), sorted.map { it.risk })
    }
}
