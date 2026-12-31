package com.kairose.notes

import com.kairose.notes.Markdown.Block
import com.kairose.notes.Markdown.Run
import org.junit.Assert.assertEquals
import org.junit.Test

class MarkdownTest {
    @Test
    fun blocks() {
        val text = "# T\n\na  \nb\n\n- [x] done  \n  more\n  - sub\n1. one\n\n> q\n> r\n\n```\nx\n\ny\n```\n\n" +
            "| a | b\\|c |\n| --- | --- |\n| 1 | 2<br>3 |\n\n---\n#tag"
        val want = listOf<Block>(
            Block.Heading(1, "T"),
            Block.Paragraph("a\nb"),
            Block.Item(0, "•", true, "done\nmore"),
            Block.Item(2, "•", null, "sub"),
            Block.Item(0, "1.", null, "one"),
            Block.Quote("q\nr"),
            Block.Code("x\n\ny"),
            Block.Table(listOf(listOf("a", "b|c"), listOf("1", "2\n3"))),
            Block.Rule,
            Block.Paragraph("#tag"),
        )
        assertEquals(want, Markdown.blocks(text))
        assertEquals(listOf<Block>(Block.Code("open")), Markdown.blocks("```\nopen"))
    }

    @Test
    fun inline() {
        assertEquals(
            listOf(Run("a ", bold = true), Run("b", bold = true, italic = true), Run(" c")),
            Markdown.inline("**a *b*** c"),
        )
        assertEquals(listOf(Run("*x* snake_case_name 2 * 3 * 4")), Markdown.inline("\\*x\\* snake_case_name 2 * 3 * 4"))
        assertEquals(listOf(Run("gone", strike = true), Run(" "), Run("a`b", code = true)), Markdown.inline("~~gone~~ ``a`b``"))
        assertEquals(
            listOf(
                Run("see "), Run("bold", bold = true, link = "https://x.y/a_b"), Run(" "),
                Run("https://z.w", link = "https://z.w"), Run("."),
            ),
            Markdown.inline("see [**bold**](https://x.y/a_b) https://z.w."),
        )
        assertEquals(listOf(Run("https://a.b", link = "https://a.b")), Markdown.inline("<https://a.b>"))
        assertEquals(listOf(Run("[attachment: a.pdf]")), Markdown.inline("[attachment: a.pdf]"))
        assertEquals(listOf(Run("**open")), Markdown.inline("**open"))
    }
}
