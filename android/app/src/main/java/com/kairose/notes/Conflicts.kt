package com.kairose.notes

/** A conflict copy and the file that it is a second version of, if that still exists. */
data class Conflict(val copy: Note, val original: Note?) {
    val id: String get() = copy.id
    val inInbox: Boolean get() = copy.inInbox

    /** True if both hold the same text, so that nothing needs to be chosen. */
    val identical: Boolean
        get() = original?.body != null && copy.body != null && ConflictLogic.sameText(original.body, copy.body)

    /** Both texts must be known before anything is decided. */
    val ready: Boolean get() = copy.body != null && (original == null || original.body != null)
}

/** Rules shared with Conflicts.swift. No Android classes here. */
object ConflictLogic {
    enum class Choice { KEEP_ORIGINAL, KEEP_CONFLICT, KEEP_BOTH, MERGE }

    /**
     * What to do for a choice. The archive only ever receives files by moving them.
     *
     * @property text a new note for the inbox, or null if nothing is to be sent
     * @property archiveOriginal also retire the original. Only for inbox files: they
     *   have not reached Apple Notes yet, and would be imported next to the chosen text.
     */
    data class Plan(val text: String?, val archiveOriginal: Boolean)

    const val MERGED = " (병합)"
    const val COPY = " (충돌 사본)"

    fun sameText(a: String, b: String): Boolean =
        NoteLogic.normalizeNewlines(a).trimEnd() == NoteLogic.normalizeNewlines(b).trimEnd()

    fun plan(conflict: Conflict, choice: Choice, merged: String = ""): Plan {
        val original = conflict.original
        val copyText = conflict.copy.body.orEmpty()
        val title = (original ?: conflict.copy).title
        fun new(text: String, mark: String): Plan {
            // Notes already has the original, so sending the same text would only duplicate it.
            if (text.isBlank() || (original != null && sameText(text, original.body.orEmpty()))) return Plan(null, false)
            return Plan(titled(text, title, mark), mark == MERGED && conflict.inInbox && original != null)
        }
        return when (choice) {
            Choice.KEEP_ORIGINAL -> Plan(null, false)
            Choice.KEEP_CONFLICT -> new(copyText, MERGED)
            Choice.KEEP_BOTH -> new(copyText, COPY)
            Choice.MERGE -> new(merged, MERGED)
        }
    }

    /** Marks the title. The first line is the title in Apple Notes; if it is something else, a title line is added. */
    fun titled(text: String, title: String, mark: String): String {
        val lines = NoteLogic.normalizeNewlines(text).trimEnd().split("\n").dropWhile { it.isBlank() }
        val first = NoteLogic.firstLine(lines.firstOrNull().orEmpty())
        val name = title.trim()
        return when {
            first.endsWith(mark.trim()) -> lines.joinToString("\n")
            name.isEmpty() || first == name -> (listOf(first + mark) + lines.drop(1)).joinToString("\n")
            else -> (listOf(name + mark, "") + lines).joinToString("\n")
        }
    }

    private const val MARK = ".sync-conflict-"
    private val details = Regex("\\.sync-conflict-(\\d{4})(\\d\\d)(\\d\\d)-(\\d\\d)(\\d\\d)(\\d\\d)-([^.]+)")

    /** The time (in the clock of the device that made the copy) and the device in a Syncthing name. */
    fun origin(name: String): Pair<String, String>? {
        val g = details.findAll(name).lastOrNull()?.groupValues ?: return null
        return Pair("${g[1]}-${g[2]}-${g[3]} ${g[4]}:${g[5]}", g[7])
    }

    /** The name that a conflict copy was made from. */
    fun originalName(name: String): String =
        name.substringBefore(MARK) + (if (name.contains('.')) "." + name.substringAfterLast('.') else "")

    /**
     * Pairs by folder and name. When a note was moved or renamed on the Mac,
     * its conflict copies stay behind, so then the 8-character code decides.
     */
    fun pair(notes: List<Note>): List<Conflict> {
        val (copies, files) = notes.partition { it.isConflict }
        if (copies.isEmpty()) return emptyList()
        val byPath = files.associateBy { it.id }
        val byHash = files.filter { !it.inInbox && it.hash != null }.groupBy { it.hash }
        return copies.map { copy ->
            val path = copy.id.substringBeforeLast('/', "")
            val name = originalName(copy.fileName)
            val same = byPath[if ('/' in copy.id) "$path/$name" else name]
            val moved = if (copy.inInbox || copy.hash == null) null else byHash[copy.hash]?.singleOrNull()
            Conflict(copy, same ?: moved)
        }
    }

    // ---------- line diff ----------

    enum class Side { BOTH, ORIGINAL, CONFLICT }

    data class Line(val side: Side, val text: String)

    private const val MAX_CELLS = 1_000_000L

    fun diff(original: String, conflict: String): List<Line> {
        val a = NoteLogic.normalizeNewlines(original).trimEnd().split("\n")
        val b = NoteLogic.normalizeNewlines(conflict).trimEnd().split("\n")
        var head = 0
        while (head < a.size && head < b.size && a[head] == b[head]) head++
        var tail = 0
        while (tail < a.size - head && tail < b.size - head && a[a.size - 1 - tail] == b[b.size - 1 - tail]) tail++
        val x = a.subList(head, a.size - tail)
        val y = b.subList(head, b.size - tail)
        val out = ArrayList<Line>()
        a.subList(0, head).mapTo(out) { Line(Side.BOTH, it) }
        if (x.size.toLong() * y.size > MAX_CELLS) {
            // Too long to compare line by line: show one block after the other.
            x.mapTo(out) { Line(Side.ORIGINAL, it) }
            y.mapTo(out) { Line(Side.CONFLICT, it) }
        } else {
            val common = Array(x.size + 1) { IntArray(y.size + 1) }
            for (i in x.indices.reversed()) for (j in y.indices.reversed()) {
                common[i][j] = if (x[i] == y[j]) common[i + 1][j + 1] + 1 else maxOf(common[i + 1][j], common[i][j + 1])
            }
            var i = 0
            var j = 0
            while (i < x.size || j < y.size) {
                if (i < x.size && j < y.size && x[i] == y[j]) {
                    out.add(Line(Side.BOTH, x[i]))
                    i++
                    j++
                } else if (j == y.size || (i < x.size && common[i + 1][j] >= common[i][j + 1])) {
                    out.add(Line(Side.ORIGINAL, x[i++]))
                } else {
                    out.add(Line(Side.CONFLICT, y[j++]))
                }
            }
        }
        a.subList(a.size - tail, a.size).mapTo(out) { Line(Side.BOTH, it) }
        return out
    }

    /** A starting point for the merged text that has every line of both versions. */
    fun mergeStart(conflict: Conflict): String {
        val copy = NoteLogic.normalizeNewlines(conflict.copy.body.orEmpty()).trimEnd()
        val original = conflict.original?.body ?: return copy
        return if (original.isBlank()) copy else diff(original, copy).joinToString("\n") { it.text }
    }
}
