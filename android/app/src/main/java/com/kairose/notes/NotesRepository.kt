package com.kairose.notes

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.io.IOException
import java.time.Instant

data class Note(
    /** Path below notes/. */
    val id: String,
    val documentId: String,
    val folder: List<String>,
    val fileName: String,
    val title: String,
    val modified: Long,
    val fileDate: Long,
    val size: Long,
    /** Text without the header, or null if it is not read yet. */
    val body: String? = null,
) {
    val hash: String? get() = NoteLogic.hashFromName(fileName)
    val isConflict: Boolean get() = NoteLogic.isConflict(fileName)
}

data class Listing(val notes: List<Note>, val pending: Int, val hasNotesFolder: Boolean)

/** All file access, through the Storage Access Framework. Calls block, so run them off the main thread. */
class NotesRepository(private val resolver: ContentResolver) {
    private class Entry(val id: String, val name: String, val isFolder: Boolean, val modified: Long, val size: Long)

    private fun children(tree: Uri, documentId: String): List<Entry> {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, documentId)
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
            Document.COLUMN_LAST_MODIFIED, Document.COLUMN_SIZE,
        )
        val out = ArrayList<Entry>()
        val cursor = resolver.query(uri, columns, null, null, null) ?: throw IOException("Cannot list the folder")
        cursor.use {
            while (it.moveToNext()) {
                out.add(
                    Entry(
                        id = it.getString(0),
                        name = it.getString(1).orEmpty(),
                        isFolder = it.getString(2) == Document.MIME_TYPE_DIR,
                        modified = if (it.isNull(3)) 0L else it.getLong(3),
                        size = if (it.isNull(4)) 0L else it.getLong(4),
                    )
                )
            }
        }
        return out
    }

    private fun top(tree: Uri): List<Entry> = children(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun List<Entry>.folder(name: String): Entry? = firstOrNull { it.isFolder && it.name == name }

    /** Lists the files. Notes that did not change since [previous] keep their text; others have none yet. */
    fun list(tree: Uri, previous: List<Note>): Listing {
        val known = previous.associateBy { it.id }
        val top = top(tree)
        val root = top.folder("notes")
        val inbox = top.folder("inbox")
        val notes = ArrayList<Note>()
        if (root != null) walk(tree, root.id, emptyList(), known, notes)
        val pending = if (inbox == null) 0 else children(tree, inbox.id).count { !it.isFolder && NoteLogic.isNoteFile(it.name) }
        return Listing(sort(notes), pending, root != null)
    }

    private fun walk(tree: Uri, documentId: String, folder: List<String>, known: Map<String, Note>, out: MutableList<Note>) {
        for (entry in children(tree, documentId)) {
            if (entry.isFolder) {
                if (!entry.name.startsWith(".")) walk(tree, entry.id, folder + entry.name, known, out)
                continue
            }
            if (!NoteLogic.isNoteFile(entry.name)) continue
            val id = (folder + entry.name).joinToString("/")
            val old = known[id]
            val same = old != null && old.body != null && old.documentId == entry.id &&
                old.fileDate == entry.modified && old.size == entry.size
            if (old != null && same) {
                out.add(old)
            } else {
                out.add(Note(id, entry.id, folder, entry.name, NoteLogic.titleFromName(entry.name), entry.modified, entry.modified, entry.size))
            }
        }
    }

    fun sort(notes: List<Note>): List<Note> = notes.sortedWith(compareByDescending<Note> { it.modified }.thenBy { it.id })

    fun read(tree: Uri, note: Note): Note {
        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, note.documentId)
        val stream = resolver.openInputStream(uri) ?: throw IOException("Cannot open the note")
        val parsed = NoteLogic.parse(String(stream.use { it.readBytes() }, Charsets.UTF_8))
        val title = parsed.title
        return note.copy(
            title = if (title.isNullOrEmpty()) note.title else title,
            modified = parsed.modified ?: note.modified,
            body = parsed.body,
        )
    }

    /** Writes a new inbox file. Existing files are never replaced. */
    fun send(tree: Uri, text: String, title: String, hash: String?) {
        val name = NoteLogic.inboxName(title, hash, Instant.now())
        val existing = top(tree).folder("inbox")
        val inbox: Uri = if (existing != null) {
            DocumentsContract.buildDocumentUriUsingTree(tree, existing.id)
        } else {
            val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            DocumentsContract.createDocument(resolver, root, Document.MIME_TYPE_DIR, "inbox") ?: throw IOException("Cannot create the inbox")
        }
        // With a text type, some Android versions would add a second extension.
        val file = DocumentsContract.createDocument(resolver, inbox, "application/octet-stream", name)
            ?: throw IOException("Cannot create the file")
        try {
            // The name decides which note the text goes to, so it must be exact.
            if (displayName(file) != name) throw IOException("The file was renamed")
            val stream = resolver.openOutputStream(file, "w") ?: throw IOException("Cannot write the file")
            stream.use { it.write((text.trimEnd('\n') + "\n").toByteArray(Charsets.UTF_8)) }
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, file) }
            throw e
        }
    }

    private fun displayName(uri: Uri): String? {
        val cursor = resolver.query(uri, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null) ?: return null
        return cursor.use { if (it.moveToFirst()) it.getString(0) else null }
    }
}
