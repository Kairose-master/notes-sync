package com.kairose.notes

import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Rules shared with the Mac bridge and the iOS app. No Android classes here. */
object NoteLogic {
    data class Parsed(
        val body: String,
        val title: String? = null,
        val folder: String? = null,
        val modified: Long? = null,
        val noteId: String? = null,
    )

    sealed interface SaveAction {
        data object Unchanged : SaveAction
        data class Append(val text: String) : SaveAction
        data class NewNote(val text: String) : SaveAction
    }

    fun normalizeNewlines(text: String): String =
        text.removePrefix("\uFEFF").replace("\r\n", "\n").replace('\r', '\n')

    /** Splits off the header that the bridge writes. Text with any other front matter, or none, is returned whole. */
    fun parse(raw: String): Parsed {
        val text = normalizeNewlines(raw)
        val lines = text.split("\n")
        if (lines[0] != "---") return Parsed(text)
        val end = (1 until lines.size).firstOrNull { lines[it] == "---" } ?: return Parsed(text)
        val values = HashMap<String, String>()
        for (line in lines.subList(1, end)) {
            val colon = line.indexOf(':')
            if (colon > 0) values[line.substring(0, colon).trim()] = unquote(line.substring(colon + 1).trim())
        }
        val id = values["note_id"]
        if (id.isNullOrEmpty()) return Parsed(text)
        var start = end + 1
        if (start < lines.size && lines[start].isEmpty()) start++
        return Parsed(
            body = lines.subList(start, lines.size).joinToString("\n"),
            title = values["title"],
            folder = values["folder"],
            modified = values["modified"]?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() },
            noteId = id,
        )
    }

    /** Decodes a JSON string; the bridge writes values with JSON.stringify. */
    private fun unquote(value: String): String {
        if (value.length < 2 || !value.startsWith('"') || !value.endsWith('"')) return value
        val end = value.length - 1
        val out = StringBuilder()
        var i = 1
        while (i < end) {
            val c = value[i++]
            if (c != '\\' || i >= end) {
                out.append(c)
                continue
            }
            val e = value[i++]
            val code = if (e == 'u' && i + 4 <= end) value.substring(i, i + 4).toIntOrNull(16) else null
            if (code != null) {
                out.append(code.toChar())
                i += 4
                continue
            }
            out.append(
                when (e) {
                    'n' -> '\n'
                    't' -> '\t'
                    'r' -> '\r'
                    'b' -> '\b'
                    'f' -> '\u000C'
                    else -> e
                }
            )
        }
        return out.toString()
    }

    // ---------- file names ----------

    private const val CONFLICT = ".sync-conflict-"
    private val extensions = setOf("md", "markdown", "txt")
    private val hashAtEnd = Regex("-([0-9a-fA-F]{8})\$")
    private val stamp = DateTimeFormatter.ofPattern("yyyyMMdd-HHmmssSSS", Locale.ROOT)

    fun isNoteFile(name: String): Boolean =
        !name.startsWith(".") && !name.startsWith("~syncthing~") &&
            name.substringAfterLast('.', "").lowercase(Locale.ROOT) in extensions

    fun isConflict(name: String): Boolean = name.contains(CONFLICT)

    private fun stem(name: String): String = name.substringBeforeLast('.').substringBefore(CONFLICT)

    /** The 8 characters that identify a note, as in "title-1a2b3c4d.md". */
    fun hashFromName(name: String): String? =
        if (isNoteFile(name)) hashAtEnd.find(stem(name))?.groupValues?.get(1)?.lowercase(Locale.ROOT) else null

    fun titleFromName(name: String): String = if (hashFromName(name) == null) stem(name) else stem(name).dropLast(9)

    /**
     * At most 60 characters and 120 UTF-8 bytes: the bridge and Syncthing add
     * to the name, and file systems allow 255 bytes.
     */
    fun sanitize(title: String): String {
        val clean = Normalizer.normalize(title, Normalizer.Form.NFC)
            .replace(Regex("[\\u0000-\\u001f\\u007f-\\u009f\\u200e\\u200f\\u2028-\\u202e\\u2066-\\u2069]"), " ")
            .replace(Regex("[/\\\\:*?\"<>|]"), "")
            .replace(Regex("\\s+"), " ")
            .trimStart('.', ' ')
        val out = StringBuilder()
        var bytes = 0
        var count = 0
        var i = 0
        while (i < clean.length && count < 60) {
            val part = String(Character.toChars(clean.codePointAt(i)))
            bytes += part.toByteArray(Charsets.UTF_8).size
            if (bytes > 120) break
            out.append(part)
            i += part.length
            count++
        }
        // A title must not make the file look like a conflict copy.
        return out.toString().replace(CONFLICT, "-sync-conflict-").trimEnd('.', ' ').ifEmpty { "Untitled" }
    }

    fun timeStamp(time: Instant, zone: ZoneId = ZoneId.systemDefault()): String = stamp.format(time.atZone(zone))

    /** The beginning of the text on one line, without the title and most Markdown signs. */
    fun preview(title: String, body: String): String {
        val lines = body.take(1000).split("\n").map { line ->
            line.trim().replace(Regex("^(?:#{1,6}\\s+|>\\s?|[-*+]\\s+(?:\\[[ xX]]\\s+)?|```.*$)"), "")
                .replace(Regex("\\*\\*|~~|`"), "").replace(Regex("\\\\(?=[!-/:-@\\[-`{-~])"), "").trim()
        }.filter { it.isNotEmpty() }
        val rest = if (lines.firstOrNull() == title.trim()) lines.drop(1) else lines
        return rest.joinToString(" ").take(140)
    }

    fun firstLine(text: String): String =
        normalizeNewlines(text).split("\n").firstOrNull { it.isNotBlank() }.orEmpty()
            .trim().replace(Regex("^#{1,6}\\s+"), "")

    /**
     * The time stamp keeps names unique, so that two additions to one note
     * never overwrite each other. A hash at the end means "append".
     */
    fun inboxName(title: String, hash: String?, time: Instant, zone: ZoneId = ZoneId.systemDefault()): String {
        val base = timeStamp(time, zone) + "-" + sanitize(title)
        if (hash != null) return "$base-$hash.md"
        // A title such as "Meeting-20261231" would look like a hash.
        return if (hashAtEnd.containsMatchIn(base)) "${base}_.md" else "$base.md"
    }

    // ---------- saving ----------

    /**
     * The bridge can only append to a note, so other changes become a new note.
     * Without a hash the bridge cannot find the note, so everything goes into a new one.
     */
    fun decideSave(original: String, edited: String, hasHash: Boolean): SaveAction {
        val old = normalizeNewlines(original).trimEnd()
        val new = normalizeNewlines(edited).trimEnd()
        if (new.isEmpty() || new == old) return SaveAction.Unchanged
        if (hasHash && new.startsWith(old) && !joinsPrevious(old, new)) {
            return SaveAction.Append(dropBlankLines(new.substring(old.length)))
        }
        return SaveAction.NewNote(dropBlankLines(new))
    }

    /** True if the added text only alters the last visible character, such as an accent or part of an emoji. */
    private fun joinsPrevious(old: String, new: String): Boolean {
        if (old.isEmpty()) return false
        val next = new.codePointAt(old.length)
        val type = Character.getType(next)
        return old.last() == '\u200D' || next == 0x200D || next in 0x1F3FB..0x1F3FF || next in 0x1160..0x11FF ||
            type == Character.NON_SPACING_MARK.toInt() || type == Character.COMBINING_SPACING_MARK.toInt() ||
            type == Character.ENCLOSING_MARK.toInt()
    }

    private fun dropBlankLines(text: String): String = text.replace(Regex("\\A(?:[ \\t]*\\n)+"), "")
}
