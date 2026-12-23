package com.district5.gitstrip

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class MiniJsonTest {
    @Test
    fun `reads objects arrays strings numbers and literals`() {
        val v = MiniJson.parse("""{"a": [1, 2.5, -3e2], "b": "x\n\u00e9\"", "c": true, "d": null, "e": {}}""") as Map<*, *>
        assertEquals(listOf(1.0, 2.5, -300.0), v["a"])
        assertEquals("x\né\"", v["b"])
        assertEquals(true, v["c"])
        assertNull(v["d"])
        assertEquals(emptyMap<String, Any>(), v["e"])
    }

    @Test
    fun `rejects broken or hostile input`() {
        assertThrows<MiniJson.ParseException> { MiniJson.parse("{\"a\": }") }
        assertThrows<MiniJson.ParseException> { MiniJson.parse("{\"a\": 1} trailing") }
        assertThrows<MiniJson.ParseException> { MiniJson.parse("[".repeat(10_000)) }
        assertThrows<MiniJson.ParseException> { MiniJson.parse("\"unterminated") }
    }
}
