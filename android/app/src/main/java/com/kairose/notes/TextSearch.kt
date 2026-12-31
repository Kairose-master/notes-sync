package com.kairose.notes

import java.text.Normalizer

/**
 * Text search with the same rules as TextSearch.swift. No Android classes here.
 *
 * Text is compared in NFC, without case, and spaces are ignored. A choseong
 * letter such as "ㅎ" also matches any syllable that starts with it.
 */
object TextSearch {
    /** [start] is inclusive and [end] exclusive. */
    data class Span(val start: Int, val end: Int)

    /** The strings are in NFC; the spans refer to them. */
    data class Hit(val title: String, val titleSpans: List<Span>, val snippet: String, val snippetSpans: List<Span>)

    /** One word of the query. Any of the variants may match. */
    class Term(val variants: List<String>)

    private const val CHOSEONG = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"

    /** Korean keyboards join some consonants, for example ㄱ and ㅅ to ㄳ. */
    private val clusters = mapOf(
        'ㄳ' to "ㄱㅅ", 'ㄵ' to "ㄴㅈ", 'ㄶ' to "ㄴㅎ", 'ㄺ' to "ㄹㄱ", 'ㄻ' to "ㄹㅁ", 'ㄼ' to "ㄹㅂ",
        'ㄽ' to "ㄹㅅ", 'ㄾ' to "ㄹㅌ", 'ㄿ' to "ㄹㅍ", 'ㅀ' to "ㄹㅎ", 'ㅄ' to "ㅂㅅ",
    )

    private const val BEFORE = 30
    private const val SNIPPET = 160

    fun nfc(text: String): String =
        if (Normalizer.isNormalized(text, Normalizer.Form.NFC)) text else Normalizer.normalize(text, Normalizer.Form.NFC)

    fun terms(query: String): List<Term> = nfc(query).split(Regex("\\s+")).filter { it.isNotEmpty() }.map { word ->
        val plain = word.map { if (it in '\u1100'..'\u1112') CHOSEONG[it - '\u1100'] else fold(it) }.joinToString("")
        val split = plain.map { clusters[it] ?: it.toString() }.joinToString("")
        Term(listOf(plain, split).distinct())
    }

    private fun fold(c: Char): Char = Character.toLowerCase(Character.toUpperCase(c))

    private fun matches(query: Char, char: Char): Boolean {
        if (query == char) return true
        if (char.code < 128) return char in 'A'..'Z' && query == char + 32
        if (char in '가'..'힣') return query in 'ㄱ'..'ㅎ' && CHOSEONG[(char - '가') / 588] == query
        return query == fold(char)
    }

    private fun isSpace(c: Char): Boolean = c == ' ' || c == '\t' || c == '\u00A0' || c == '\u3000'

    /** The end of a match that starts exactly at [start], or -1. Spaces in the text are skipped, but not line breaks. */
    private fun matchEnd(text: String, start: Int, term: String): Int {
        var i = start
        var k = 0
        while (true) {
            if (!matches(term[k], text[i])) return -1
            i++
            if (++k == term.length) return i
            while (i < text.length && isSpace(text[i])) i++
            if (i >= text.length) return -1
        }
    }

    private fun find(text: String, term: Term, from: Int = 0, until: Int = text.length): Span? {
        for (i in from until until) for (variant in term.variants) {
            val end = matchEnd(text, i, variant)
            if (end >= 0) return Span(i, end)
        }
        return null
    }

    /** All matches that start in the range, in order and merged where they touch. */
    fun spans(text: String, terms: List<Term>, from: Int = 0, until: Int = text.length): List<Span> {
        val all = ArrayList<Span>()
        for (term in terms) {
            var at = from
            while (at < until) {
                val span = find(text, term, at, until) ?: break
                all.add(span)
                at = span.end
            }
        }
        all.sortBy { it.start }
        val out = ArrayList<Span>()
        for (span in all) {
            val last = out.lastOrNull()
            if (last != null && span.start <= last.end) out[out.size - 1] = Span(last.start, maxOf(last.end, span.end)) else out.add(span)
        }
        return out
    }

    /** Null unless every term is in the title or in the body. */
    fun search(title: String, body: String, terms: List<Term>): Hit? {
        if (terms.isEmpty()) return null
        val name = nfc(title)
        val text = nfc(body)
        var first = -1
        for (term in terms) {
            val inBody = find(text, term)
            if (inBody == null && find(name, term) == null) return null
            if (inBody != null && (first < 0 || inBody.start < first)) first = inBody.start
        }
        val (snippet, spans) = snippet(text, first, terms)
        return Hit(name, spans(name, terms), snippet, spans)
    }

    private fun snippet(text: String, match: Int, terms: List<Term>): Pair<String, List<Span>> {
        var start = maxOf(0, match - BEFORE)
        while (start < (if (match < 0) text.length else match) && text[start].isWhitespace()) start++
        if (start < text.length && text[start].isLowSurrogate() && start > 0) start--
        var end = minOf(text.length, start + SNIPPET)
        if (end < text.length && end > start && text[end - 1].isHighSurrogate()) end--
        val head = if (text.substring(0, start).isBlank()) "" else "…"
        val tail = if (end < text.length) "…" else ""
        // One character for another, so that positions stay the same.
        val middle = text.substring(start, end).map { if (it == '\n' || it == '\t') ' ' else it }.joinToString("")
        val spans = if (match < 0) emptyList() else spans(text, terms, start, end).map {
            Span(it.start - start + head.length, minOf(it.end, end) - start + head.length)
        }
        return Pair(head + middle + tail, spans)
    }

    /** Every folder that has notes, and the folders above them. */
    fun folders(paths: Collection<List<String>>): List<List<String>> =
        paths.distinct().flatMap { path -> (1..path.size).map { path.subList(0, it).toList() } }.distinct()
            .sortedWith { a, b -> a.joinToString("\u0001").compareTo(b.joinToString("\u0001"), ignoreCase = true) }

    /** An empty filter means all folders. Subfolders are included. */
    fun inFolder(path: List<String>, filter: List<String>): Boolean =
        path.size >= filter.size && path.subList(0, filter.size) == filter
}
