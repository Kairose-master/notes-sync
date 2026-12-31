package com.kairose.notes

import java.text.Normalizer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TextSearchTest {
    private fun hit(query: String, title: String, body: String = "") = TextSearch.search(title, body, TextSearch.terms(query))

    private fun marked(text: String, spans: List<TextSearch.Span>) = spans.map { text.substring(it.start, it.end) }

    private fun titles(query: String, title: String) = hit(query, title)?.let { marked(it.title, it.titleSpans) }

    @Test
    fun plainText() {
        assertEquals(listOf("Meeting"), titles("mEETing", "Weekly Meeting"))
        assertEquals(listOf("买菜"), titles("买菜", "周末买菜清单"))
        assertEquals(listOf("É"), titles("é", "CAFÉ"))
        assertNull(hit("없음", "회의 메모", "본문"))
        assertNull(hit("  ", "회의"))
    }

    @Test
    fun normalization() {
        val nfd = Normalizer.normalize("회의 메모", Normalizer.Form.NFD)
        assertEquals(listOf("회의"), titles("회의", nfd))
        assertEquals(listOf("회의"), titles(Normalizer.normalize("회의", Normalizer.Form.NFD), "회의 메모"))
    }

    @Test
    fun spaces() {
        assertEquals(listOf("회의 메모"), titles("회의메모", "오늘 회의 메모"))
        assertEquals(listOf("회의메모"), titles("회의 메모", "오늘 회의메모"))
        assertNull(hit("회의", "", "회\n의"))
    }

    @Test
    fun choseong() {
        assertEquals(listOf("회의"), titles("ㅎㅇ", "주간 회의"))
        assertEquals(listOf("회의 메모"), titles("ㅎㅇㅁㅁ", "회의 메모"))
        assertEquals(listOf("장보기"), titles("장ㅂㄱ", "장보기 목록"))
        assertEquals(listOf("ㅎㅇ"), titles("ㅎㅇ", "ㅎㅇ 안녕"))
        assertEquals(listOf("감사"), titles("ㄳ", "감사 인사"))
        assertEquals(listOf("ㄳ"), titles("ㄳ", "ㄳ"))
        assertEquals(listOf("빵"), titles("ㅃ", "빵집"))
        assertNull(hit("ㅂ", "빵집"))
        assertEquals(listOf("회의"), titles("\u1112\u110B", "회의"))
        assertNull(hit("ㅏ", "가"))
    }

    @Test
    fun allTermsMustMatch() {
        assertNotNull(hit("회의 milk", "회의", "buy MILK"))
        assertNull(hit("회의 eggs", "회의", "buy milk"))
    }

    @Test
    fun snippets() {
        val body = "가".repeat(200) + "\n장보기 목록\n" + "나".repeat(300)
        val hit = hit("ㅈㅂㄱ", "제목", body)!!
        assertEquals(listOf("장보기"), marked(hit.snippet, hit.snippetSpans))
        assertTrue(hit.snippet.startsWith("…") && hit.snippet.endsWith("…"))
        assertFalse(hit.snippet.contains('\n'))
        assertTrue(hit.snippet.length <= 162)
        val titleOnly = hit("제목", "제목", "\n첫 줄\n둘째")!!
        assertEquals("첫 줄 둘째", titleOnly.snippet)
        assertEquals(emptyList<TextSearch.Span>(), titleOnly.snippetSpans)
        assertEquals("", hit("제목", "제목", "")!!.snippet)
        val emoji = hit("x", "", "😀".repeat(100) + "x" + "😀".repeat(100))!!.snippet
        assertFalse(emoji[1].isLowSurrogate())
        assertFalse(emoji[emoji.length - 2].isHighSurrogate())
    }

    @Test
    fun folders() {
        val list = TextSearch.folders(listOf(listOf("iCloud", "일", "회의"), listOf("iCloud", "메모")))
        assertEquals(listOf(listOf("iCloud"), listOf("iCloud", "메모"), listOf("iCloud", "일"), listOf("iCloud", "일", "회의")), list)
        assertTrue(TextSearch.inFolder(listOf("a", "b"), listOf("a")))
        assertTrue(TextSearch.inFolder(listOf("a"), emptyList()))
        assertFalse(TextSearch.inFolder(listOf("ab"), listOf("a")))
        assertFalse(TextSearch.inFolder(listOf("a"), listOf("a", "b")))
    }

    @Test
    fun thousandsOfNotes() {
        val bodies = List(3000) { "회의 메모 $it 장보기 buy milk 买菜 ".repeat(40) }
        val terms = TextSearch.terms("ㅎㅇ 2999")
        val start = System.nanoTime()
        assertEquals(1, bodies.count { TextSearch.search("제목", it, terms) != null })
        assertTrue((System.nanoTime() - start) / 1_000_000 < 3000)
    }
}
