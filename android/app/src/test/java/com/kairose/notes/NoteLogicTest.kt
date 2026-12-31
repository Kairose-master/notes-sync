package com.kairose.notes

import com.kairose.notes.NoteLogic.SaveAction
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NoteLogicTest {
    @Test
    fun frontMatter() {
        val parsed = NoteLogic.parse(
            "---\ntitle: \"a\\\"b \\u003c한글\"\nfolder: \"iCloud/x\"\nmodified: 1970-01-01T00:00:01.000Z\n" +
                "note_id: \"x-coredata://1/p1\"\n---\n\nhi\n"
        )
        assertEquals(NoteLogic.Parsed("hi\n", "a\"b <한글", "iCloud/x", 1000L, "x-coredata://1/p1"), parsed)
        assertEquals("x", NoteLogic.parse("---\r\nnote_id: \"p\"\r\n---\r\n\r\nx").body)
        for (plain in listOf("---\ntags: x\n---\nhi", "hi", "", "---\nnote_id: \"open\"")) {
            assertEquals(NoteLogic.Parsed(plain), NoteLogic.parse(plain))
        }
    }

    @Test
    fun names() {
        assertEquals("0a1b2c3d", NoteLogic.hashFromName("제목-0A1b2c3d.md"))
        assertNull(NoteLogic.hashFromName("제목-0a1b2c3.md"))
        val conflict = "제목-0a1b2c3d.sync-conflict-20261231-101010-ABCDEFG.md"
        assertTrue(NoteLogic.isConflict(conflict))
        assertEquals("0a1b2c3d", NoteLogic.hashFromName(conflict))
        assertEquals("제목", NoteLogic.titleFromName(conflict))
        val names = listOf("a.md", "b.TXT", ".h.md", "c.pdf", "md", "~syncthing~x.md", ".syncthing.a.md.tmp")
        assertEquals(listOf("a.md", "b.TXT"), names.filter { NoteLogic.isNoteFile(it) })
    }

    @Test
    fun sanitize() {
        assertEquals("abcde 한글 中文", NoteLogic.sanitize("  a/b\\c:d*e?\"<>|\n한글 中文. "))
        assertEquals("Untitled", NoteLogic.sanitize("../.."))
        assertEquals(40, NoteLogic.sanitize("가".repeat(99)).length)
        assertEquals(60, NoteLogic.sanitize("a".repeat(99)).length)
    }

    @Test
    fun inboxNames() {
        val time = Instant.ofEpochMilli(123)
        assertEquals("19700101-000000123-회의록-0a1b2c3d.md", NoteLogic.inboxName("회의/록", "0a1b2c3d", time, ZoneOffset.UTC))
        val new = NoteLogic.inboxName("Meeting-20261231", null, time, ZoneOffset.UTC)
        assertEquals("19700101-000000123-Meeting-20261231_.md", new)
        assertNull(NoteLogic.hashFromName(new))
        assertNull(NoteLogic.hashFromName(NoteLogic.inboxName("", null, time, ZoneOffset.UTC)))
    }

    @Test
    fun decideSave() {
        val old = "# T\n\nmilk\n"
        fun decide(edited: String) = NoteLogic.decideSave(old, edited, true)
        assertEquals(SaveAction.Unchanged, decide(old))
        assertEquals(SaveAction.Unchanged, decide("# T\n\nmilk\n\n  "))
        assertEquals(SaveAction.Unchanged, decide(" \n"))
        assertEquals(SaveAction.Append("eggs"), decide("# T\r\n\r\nmilk\r\n\r\neggs\r\n"))
        assertEquals(SaveAction.Append("  - eggs"), decide("# T\n\nmilk\n  - eggs"))
        assertEquals(SaveAction.Append(" and eggs"), decide("# T\n\nmilk and eggs"))
        assertEquals(SaveAction.NewNote("# T\n\nsoy milk\neggs"), decide("# T\n\nsoy milk\neggs"))
        assertEquals(SaveAction.NewNote("# T"), decide("# T"))
        assertEquals(SaveAction.NewNote("# T\n\nmilk\neggs"), NoteLogic.decideSave(old, "# T\n\nmilk\neggs", false))
        assertEquals(SaveAction.NewNote("x"), NoteLogic.decideSave("", "\n\nx", false))
        assertEquals(SaveAction.NewNote("👩\u200D💻"), NoteLogic.decideSave("👩", "👩\u200D💻", true))
        assertEquals("제목", NoteLogic.firstLine("\n ## 제목 \nx"))
    }

    @Test
    fun preview() {
        assertEquals("우유 * 인용", NoteLogic.preview("회의", "# 회의\n\n- [x] **우유** \\*\n> 인용\n"))
        assertEquals("첫 줄", NoteLogic.preview("다른 제목", "첫 줄"))
        assertEquals(false, NoteLogic.isConflict(NoteLogic.inboxName("a.sync-conflict-b", null, Instant.EPOCH)))
    }
}
