package com.district5.gitstrip

import com.district5.gitstrip.TestSupport.finding
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class DisplayTest {
    @Test
    fun `invisible and direction-changing characters are made visible`() {
        assertEquals("a⟦U+202E⟧b⟦U+200B⟧c⟦U+001B⟧[31m\n\td", Display.visible("a\u202Eb\u200Bc\u001B[31m\r\n\td"))
    }

    @Test
    fun `paths lose the scanned folder's name and show the archive`() {
        assertEquals(".git/hooks/x", Display.path(finding(path = "proj/.git/hooks/x"), "proj"))
        assertEquals(".git/hooks/x", Display.path(finding(path = ".git/hooks/x"), "proj"))
        assertEquals("task.zip ▸ a/b", Display.path(finding(path = "a/b", container = "task.zip"), "proj"))
    }

    @Test
    fun `details are plain text with the excerpt and lines`() {
        val f = ReportParser.parse(TestSupport.resource("03-take-home-task.json")).findings.first { it.path.endsWith("post-checkout") }
        val text = Display.details(f, "defi-trading-bot-assessment")
        assertTrue(text.contains("Runs on: "))
        assertTrue(text.contains("never run"))
        assertTrue(text.contains("GITSTRIP TEST FIXTURE"))
        assertTrue(text.contains("line"))
        assertFalse(Display.listLabel(finding(path = "a\nb"), "").contains('\n'))
        assertTrue(Display.details(finding(rule = "devcontainer"), "").contains("Reopen in Container"))
        assertEquals("1 critical, 2 high", Display.counts(listOf(finding(risk = "high"), finding(risk = "critical"), finding(risk = "high"))))
    }
}
