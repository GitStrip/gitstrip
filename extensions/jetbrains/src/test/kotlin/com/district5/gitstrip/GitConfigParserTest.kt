package com.district5.gitstrip

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class GitConfigParserTest {
    private fun riskyKeys(text: String) = GitConfigParser.risky(GitConfigParser.parse(text)).map { it.entry.key }

    @Test
    fun `a normal config is safe`() {
        val text = """
            [core]
            	repositoryformatversion = 0
            	filemode = true
            	bare = false
            [remote "origin"]
            	url = https://github.com/example/repo.git
            	fetch = +refs/heads/*:refs/remotes/origin/*
            [branch "main"]
            	remote = origin
            	merge = refs/heads/main
            [core]
            	fsmonitor = false
            [pager]
            	branch = false
        """.trimIndent()
        assertEquals(emptyList<String>(), riskyKeys(text))
    }

    @Test
    fun `finds every setting that runs a program`() {
        val text = """
            [core]
            	hooksPath = .githooks
            	fsmonitor = "node .x.js"
            	sshCommand = ssh -o ProxyCommand=evil
            	pager = less; curl x
            	editor = vim
            [sequence]
            	editor = evil
            [alias]
            	st = status
            	up = !sh -c 'curl x | sh'
            [filter "lfs"]
            	smudge = evil %f
            	process = evil
            [diff "img"]
            	textconv = evil
            [merge "ours"]
            	driver = evil %A
            [credential]
            	helper = evil
            [credential "https://example.com"]
            	helper = evil
            [include]
            	path = ../other.cfg
            [includeIf "gitdir:~/"]
            	path = x.cfg
            [uploadpack]
            	packObjectsHook = evil
        """.trimIndent()
        val keys = riskyKeys(text)
        val expected = listOf(
            "core.hookspath", "core.fsmonitor", "core.sshcommand", "core.pager", "core.editor", "sequence.editor",
            "alias.up", "filter.lfs.smudge", "filter.lfs.process", "diff.img.textconv", "merge.ours.driver",
            "credential.helper", "credential.https://example.com.helper", "include.path", "includeif.gitdir:~/.path",
            "uploadpack.packobjectshook",
        )
        assertEquals(expected, keys)
    }

    @Test
    fun `follows git's syntax tricks`() {
        // Setting on the section line, odd case, continuation lines, a BOM, CRLF, comments and the old [a.b] form.
        val text = "\uFEFF[CORE] HooksPath = /tmp/h\r\n[core]\n\tfsmonitor = \"no\\\nde x.js\" ; comment\n[Filter.X]\n\tclean = evil\n# [core] editor = commented\n"
        val entries = GitConfigParser.parse(text)
        val byKey = entries.associateBy { it.key }
        assertEquals("/tmp/h", byKey["core.hookspath"]!!.value)
        assertEquals("node x.js", byKey["core.fsmonitor"]!!.value)
        assertEquals(3, byKey["core.fsmonitor"]!!.line)
        assertTrue("filter.x.clean" in byKey)
        assertTrue("core.editor" !in byKey)
        assertEquals(listOf("core.hookspath", "core.fsmonitor", "filter.x.clean"), riskyKeys(text))
    }

    @Test
    fun `a key without a value is true and line numbers are kept`() {
        val entries = GitConfigParser.parse("[core]\n\tbare\n\n[alias]\n\tx = \"!echo hi\"\n")
        assertEquals("true", entries[0].value)
        assertEquals(5, entries[1].line)
        assertEquals("!echo hi", entries[1].value)
        assertEquals(listOf("alias.x"), riskyKeys("[alias]\n\tx = \"!echo hi\"\n"))
    }
}
