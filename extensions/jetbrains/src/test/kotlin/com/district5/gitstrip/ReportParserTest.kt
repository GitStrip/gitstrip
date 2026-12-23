package com.district5.gitstrip

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class ReportParserTest {
    @Test
    fun `reads the take-home task report`() {
        val report = ReportParser.parse(TestSupport.resource("03-take-home-task.json"))
        assertEquals(4, report.findings.size)
        val hook = report.findings.first { it.path == ".git/hooks/post-checkout" }
        assertEquals("git-hook", hook.rule)
        assertEquals("gitHook", hook.kind)
        assertEquals(Risk.CRITICAL, hook.riskLevel)
        assertEquals("remove", hook.action)
        assertEquals("", hook.container)
        assertNotNull(hook.excerpt)
        assertTrue(hook.indicators.any { it.rule == "credentials" && it.lines.isNotEmpty() })
        assertTrue(report.findings.any { it.rule == "npm-lifecycle" && it.action == "warn" && it.risk == "high" })
        assertTrue(report.version!!.isNotEmpty())
    }

    @Test
    fun `reads the other fixtures and a clean project`() {
        assertEquals(16, ReportParser.parse(TestSupport.resource("12-editor-ai-and-tool-configs.json")).findings.size)
        assertEquals(6, ReportParser.parse(TestSupport.resource("19-editor-builds-and-environments.json")).findings.size)
        assertEquals(0, ReportParser.parse(TestSupport.resource("01-clean-project.json")).findings.size)
    }

    @Test
    fun `tolerates missing optional fields and refuses non-reports`() {
        val r = ReportParser.parse("""{"findings":[{"rule":"git-hook","path":"a"}]}""")
        assertEquals("info", r.findings.single().risk)
        assertEquals("warn", r.findings.single().action)
        assertThrows<Exception> { ReportParser.parse("[]") }
        assertThrows<Exception> { ReportParser.parse("not json") }
    }
}
