package com.kairose.notes

import com.kairose.notes.ConflictLogic.Choice
import com.kairose.notes.ConflictLogic.Line
import com.kairose.notes.ConflictLogic.Plan
import com.kairose.notes.ConflictLogic.Side
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConflictLogicTest {
    private val mark = ".sync-conflict-20260102-030405-ABCDEFG"

    private fun note(path: String, body: String? = "", inbox: Boolean = false): Note {
        val parts = path.split("/")
        val id = if (inbox) "/inbox/$path" else path
        return Note(id, "doc", parts.dropLast(1), parts.last(), NoteLogic.titleFromName(parts.last()), 0, 0, 0, body, "", inbox)
    }

    @Test
    fun names() {
        assertEquals(Pair("2026-01-02 03:04", "ABCDEFG"), ConflictLogic.origin("회의-0a1b2c3d$mark.md"))
        assertEquals("icloud", ConflictLogic.origin("a.sync-conflict-20260102-030405-icloud.md")?.second)
        assertNull(ConflictLogic.origin("a.md"))
        assertEquals("회의-0a1b2c3d.md", ConflictLogic.originalName("회의-0a1b2c3d$mark.md"))
    }

    @Test
    fun pairs() {
        val notes = listOf(
            note("일/회의-0a1b2c3d.md"), note("일/회의-0a1b2c3d$mark.md"),
            note("옛/장보기-11111111$mark.md"), note("새/장보기-11111111.md"),
            note("일/없음-22222222$mark.md"),
            note("m.md", inbox = true), note("m$mark.md", inbox = true),
            note("m$mark.md"),
        )
        assertEquals(
            listOf("일/회의-0a1b2c3d.md", "새/장보기-11111111.md", null, "/inbox/m.md", null),
            ConflictLogic.pair(notes).map { it.original?.id },
        )
    }

    @Test
    fun plans() {
        val conflict = Conflict(note("회의-0a1b2c3d$mark.md", "# 회의\n사본\n"), note("회의-0a1b2c3d.md", "# 회의\n원본\n"))
        assertEquals(Plan(null, false), ConflictLogic.plan(conflict, Choice.KEEP_ORIGINAL))
        assertEquals(Plan("회의 (병합)\n사본", false), ConflictLogic.plan(conflict, Choice.KEEP_CONFLICT))
        assertEquals(Plan("회의 (충돌 사본)\n사본", false), ConflictLogic.plan(conflict, Choice.KEEP_BOTH))
        assertEquals(Plan("회의 (병합)\n\n둘 다", false), ConflictLogic.plan(conflict, Choice.MERGE, "둘 다"))
        // The same text as the original is never sent again.
        assertEquals(Plan(null, false), ConflictLogic.plan(conflict, Choice.MERGE, "# 회의\r\n원본"))
        assertFalse(conflict.identical)
        assertTrue(conflict.copy(original = conflict.original!!.copy(body = "# 회의\n사본")).identical)
        assertFalse(conflict.copy(original = conflict.original!!.copy(body = null)).ready)
        val orphan = conflict.copy(original = null)
        assertEquals(Plan("회의 (병합)\n사본", false), ConflictLogic.plan(orphan, Choice.KEEP_CONFLICT))
        assertEquals("# 회의\n사본", ConflictLogic.mergeStart(orphan))
    }

    @Test
    fun inboxPlans() {
        val conflict = Conflict(note("m$mark.md", "b", true), note("m.md", "a", true))
        assertEquals(Plan("m (병합)\n\nb", true), ConflictLogic.plan(conflict, Choice.KEEP_CONFLICT))
        assertEquals(Plan("m (충돌 사본)\n\nb", false), ConflictLogic.plan(conflict, Choice.KEEP_BOTH))
        assertEquals(Plan(null, false), ConflictLogic.plan(conflict, Choice.KEEP_ORIGINAL))
        assertEquals(Plan(null, false), ConflictLogic.plan(conflict, Choice.MERGE, "a"))
    }

    @Test
    fun titles() {
        assertEquals("회의 (병합)\nx", ConflictLogic.titled("\n## 회의\nx\n", "회의", ConflictLogic.MERGED))
        assertEquals("회의 (병합)\nx", ConflictLogic.titled("회의 (병합)\nx", "회의", ConflictLogic.MERGED))
        assertEquals("첫 줄 (병합)\nx", ConflictLogic.titled("첫 줄\nx", "", ConflictLogic.MERGED))
    }

    @Test
    fun diffs() {
        val lines = ConflictLogic.diff("제목\n우유\n빵\n끝", "제목\n우유\n달걀\n끝\n")
        assertEquals(
            listOf(Line(Side.BOTH, "제목"), Line(Side.BOTH, "우유"), Line(Side.ORIGINAL, "빵"), Line(Side.CONFLICT, "달걀"), Line(Side.BOTH, "끝")),
            lines,
        )
        val long = List(3000) { "a$it" }.joinToString("\n")
        val other = List(3000) { "b$it" }.joinToString("\n")
        assertEquals(6000, ConflictLogic.diff(long, other).size)
        val conflict = Conflict(note("m$mark.md", "a\nc\nd"), note("m.md", "a\nb\nd"))
        assertEquals("a\nb\nc\nd", ConflictLogic.mergeStart(conflict))
    }
}
