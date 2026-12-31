package com.kairose.notes

/** A small parser for the Markdown that the bridge writes. No Android classes here. */
object Markdown {
    sealed interface Block {
        data class Heading(val level: Int, val text: String) : Block
        data class Paragraph(val text: String) : Block
        data class Item(val indent: Int, val marker: String, val checked: Boolean?, val text: String) : Block
        data class Quote(val text: String) : Block
        data class Code(val text: String) : Block
        data class Table(val rows: List<List<String>>) : Block
        data object Rule : Block
    }

    data class Run(
        val text: String,
        val bold: Boolean = false,
        val italic: Boolean = false,
        val strike: Boolean = false,
        val code: Boolean = false,
        val link: String? = null,
    )

    private val heading = Regex("(#{1,6})\\s+(.*)")
    private val rule = Regex("-{3,}|\\*{3,}|_{3,}")
    private val item = Regex("(\\s*)([-*+]|\\d{1,9}[.)])\\s+(?:\\[([ xX])\\]\\s+)?(.*)")
    private val divider = Regex(":?-{3,}:?")

    fun blocks(text: String): List<Block> {
        val lines = NoteLogic.normalizeNewlines(text).split("\n")
        val out = ArrayList<Block>()
        var joins = false
        var i = 0
        while (i < lines.size) {
            val line = lines[i++]
            val trimmed = line.trim()
            if (trimmed.isEmpty()) {
                joins = false
                continue
            }
            val ticks = trimmed.takeWhile { it == '`' }.length
            if (ticks >= 3 && !trimmed.drop(ticks).contains('`')) {
                val indent = line.takeWhile { it == ' ' }.length
                val code = ArrayList<String>()
                while (i < lines.size) {
                    val next = lines[i++]
                    val bare = next.trim()
                    if (bare.length >= ticks && bare.all { it == '`' }) break
                    code.add(next.drop(minOf(indent, next.takeWhile { it == ' ' }.length)))
                }
                out.add(Block.Code(code.joinToString("\n")))
                joins = false
                continue
            }
            val head = heading.matchEntire(trimmed)
            if (head != null) {
                out.add(Block.Heading(head.groupValues[1].length, head.groupValues[2]))
                joins = false
                continue
            }
            if (rule.matches(trimmed)) {
                out.add(Block.Rule)
                joins = false
                continue
            }
            val last = if (joins) out.lastOrNull() else null
            val merged = continued(last, line, trimmed)
            if (merged != null) out[out.size - 1] = merged else out.add(single(line, trimmed))
            joins = true
        }
        return out
    }

    /** [last] extended by this line, or null if the line starts a new block. */
    private fun continued(last: Block?, line: String, trimmed: String): Block? {
        if (item.matches(line)) return null
        val quote = trimmed.startsWith(">")
        val table = isRow(trimmed)
        return when {
            last is Block.Quote && quote -> Block.Quote(last.text + "\n" + trimmed.drop(1).trim())
            last is Block.Table && table -> {
                val row = cells(trimmed)
                if (row.all { divider.matches(it) }) last else Block.Table(last.rows + listOf(row))
            }
            quote || table -> null
            last is Block.Paragraph -> Block.Paragraph(last.text + "\n" + trimmed)
            last is Block.Item -> last.copy(text = last.text + "\n" + trimmed)
            else -> null
        }
    }

    private fun single(line: String, trimmed: String): Block {
        val entry = item.matchEntire(line)
        return when {
            entry != null -> {
                val (indent, marker, box, text) = entry.destructured
                Block.Item(indent.length, if (marker.length == 1) "•" else marker, if (box.isEmpty()) null else box != " ", text.trim())
            }
            trimmed.startsWith(">") -> Block.Quote(trimmed.drop(1).trim())
            isRow(trimmed) -> Block.Table(listOf(cells(trimmed)))
            else -> Block.Paragraph(trimmed)
        }
    }

    private fun isRow(trimmed: String) = trimmed.length > 1 && trimmed.startsWith("|") && trimmed.endsWith("|")

    private fun cells(line: String): List<String> {
        val out = ArrayList<String>()
        val cell = StringBuilder()
        var escaped = false
        for (c in line.substring(1, line.length - 1)) {
            if (c == '|' && !escaped) {
                out.add(cell.toString())
                cell.setLength(0)
                continue
            }
            if (c == '|') cell.setLength(cell.length - 1)
            cell.append(c)
            escaped = c == '\\' && !escaped
        }
        out.add(cell.toString())
        return out.map { it.trim().replace("<br>", "\n") }
    }

    fun inline(text: String): List<Run> {
        val out = ArrayList<Run>()
        parseInline(text, null, out)
        return out
    }

    private fun parseInline(text: String, link: String?, out: MutableList<Run>) {
        val open = ArrayList<String>()
        val plain = StringBuilder()

        fun style(content: String, code: Boolean = false, href: String? = link) = Run(
            text = content,
            bold = "**" in open || "__" in open,
            italic = "*" in open || "_" in open,
            strike = "~~" in open,
            code = code,
            link = href,
        )

        fun flush() {
            if (plain.isNotEmpty()) out.add(style(plain.toString()))
            plain.setLength(0)
        }

        var i = 0
        while (i < text.length) {
            val c = text[i]
            if (c == '\\' && i + 1 < text.length && isPunctuation(text[i + 1])) {
                plain.append(text[i + 1])
                i += 2
                continue
            }
            if (c == '`') {
                var ticks = 1
                while (i + ticks < text.length && text[i + ticks] == '`') ticks++
                val end = closingTicks(text, i + ticks, ticks)
                if (end < 0) {
                    plain.append("`".repeat(ticks))
                    i += ticks
                    continue
                }
                flush()
                var code = text.substring(i + ticks, end)
                if (code.length > 2 && code.startsWith(' ') && code.endsWith(' ')) code = code.substring(1, code.length - 1)
                out.add(style(code, code = true))
                i = end + ticks
                continue
            }
            if (link == null && c == '<' && isUrl(text, i + 1)) {
                val end = text.indexOf('>', i)
                if (end > 0 && text.substring(i + 1, end).none { it.isWhitespace() }) {
                    flush()
                    val url = text.substring(i + 1, end)
                    out.add(style(url, href = url))
                    i = end + 1
                    continue
                }
            }
            if (link == null && c == '[') {
                val middle = labelEnd(text, i + 1)
                val end = if (middle >= 0) text.indexOf(')', middle + 2) else -1
                if (end > 0) {
                    flush()
                    val inner = ArrayList<Run>()
                    parseInline(text.substring(i + 1, middle), text.substring(middle + 2, end), inner)
                    val outer = style("")
                    for (run in inner) {
                        out.add(run.copy(bold = run.bold || outer.bold, italic = run.italic || outer.italic, strike = run.strike || outer.strike))
                    }
                    i = end + 1
                    continue
                }
            }
            if (link == null && c == 'h' && isUrl(text, i) && (i == 0 || !text[i - 1].isLetterOrDigit())) {
                var end = i
                while (end < text.length && !text[end].isWhitespace() && text[end] !in "<>*") end++
                while (text[end - 1] in ".,;:!?)") end--
                flush()
                val url = text.substring(i, end)
                out.add(style(url, href = url))
                i = end
                continue
            }
            if (c == '*' || c == '_' || c == '~') {
                val single = c.toString()
                val double = single + single
                val hasDouble = text.startsWith(double, i)
                val top = open.lastOrNull()
                val marker: String? = when {
                    hasDouble && double !in open && canOpen(text, i, double) -> double
                    top != null && text.startsWith(top, i) && !text[i - 1].isWhitespace() -> top
                    c != '~' && !hasDouble && single !in open && canOpen(text, i, single) -> single
                    else -> null
                }
                if (marker == null) {
                    plain.append(c)
                    i++
                } else {
                    flush()
                    if (marker == top) open.removeAt(open.size - 1) else open.add(marker)
                    i += marker.length
                }
                continue
            }
            plain.append(c)
            i++
        }
        flush()
    }

    private fun isPunctuation(c: Char) = c in '!'..'/' || c in ':'..'@' || c in '['..'`' || c in '{'..'~'

    private fun isUrl(text: String, at: Int) = text.startsWith("https://", at) || text.startsWith("http://", at)

    private fun canOpen(text: String, at: Int, marker: String): Boolean {
        val next = at + marker.length
        if (next >= text.length || text[next].isWhitespace()) return false
        // snake_case is not emphasis.
        if (marker[0] == '_' && at > 0 && text[at - 1].isLetterOrDigit()) return false
        return text.indexOf(marker, next + 1) >= 0
    }

    private fun closingTicks(text: String, from: Int, count: Int): Int {
        var i = from
        while (i < text.length) {
            if (text[i] != '`') {
                i++
                continue
            }
            val start = i
            while (i < text.length && text[i] == '`') i++
            if (i - start == count) return start
        }
        return -1
    }

    /** Index of the "](" that ends a link label, or -1. */
    private fun labelEnd(text: String, from: Int): Int {
        var i = from
        while (i < text.length - 1) {
            when (text[i]) {
                '\\' -> i++
                '[' -> return -1
                ']' -> return if (text[i + 1] == '(') i else -1
            }
            i++
        }
        return -1
    }
}
