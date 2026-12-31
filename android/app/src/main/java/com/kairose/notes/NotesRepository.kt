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
    /** The folder that holds the file; needed to move it. */
    val parentId: String = "",
    /** Files in inbox/ have an id that starts with "/inbox/". */
    val inInbox: Boolean = false,
) {
    val hash: String? get() = NoteLogic.hashFromName(fileName)
    val isConflict: Boolean get() = NoteLogic.isConflict(fileName)
}

/** [inbox] has only the conflict copies in inbox/ and the files that they belong to. */
data class Listing(val notes: List<Note>, val pending: Int, val hasNotesFolder: Boolean, val inbox: List<Note>)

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
        val waiting = if (inbox == null) emptyList() else children(tree, inbox.id).filter { !it.isFolder && NoteLogic.isNoteFile(it.name) }
        val copies = waiting.filter { NoteLogic.isConflict(it.name) }
        val names = copies.mapTo(HashSet()) { it.name }.apply { copies.mapTo(this) { ConflictLogic.originalName(it.name) } }
        val sides = waiting.filter { it.name in names }.map {
            Note("/inbox/" + it.name, it.id, emptyList(), it.name, NoteLogic.titleFromName(it.name), it.modified, it.modified, it.size, null, inbox!!.id, true)
        }
        return Listing(sort(notes), waiting.size, root != null, sides)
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
                out.add(Note(id, entry.id, folder, entry.name, NoteLogic.titleFromName(entry.name), entry.modified, entry.modified, entry.size, null, documentId))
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
        val inbox = topFolder(tree, "inbox")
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

    private fun document(tree: Uri, id: String): Uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)

    private fun topFolder(tree: Uri, name: String): Uri {
        val existing = top(tree).folder(name)
        if (existing != null) return document(tree, existing.id)
        val root = document(tree, DocumentsContract.getTreeDocumentId(tree))
        return DocumentsContract.createDocument(resolver, root, Document.MIME_TYPE_DIR, name) ?: throw IOException("Cannot create a folder")
    }

    /**
     * Carries out a decision about a conflict. The chosen text is saved first;
     * only then are files moved to the archive. If the copy is already gone, the
     * Mac or another device dealt with it, so only text typed here is still sent.
     */
    fun resolve(tree: Uri, conflict: Conflict, plan: ConflictLogic.Plan, typed: Boolean) {
        val present = children(tree, conflict.copy.parentId).any { it.id == conflict.copy.documentId }
        if (!present && !typed) throw IOException("The conflict copy is gone")
        if (plan.text != null) send(tree, plan.text, NoteLogic.firstLine(plan.text), null)
        archive(tree, conflict.copy)
        val original = conflict.original
        if (plan.archiveOriginal && original != null) archive(tree, original)
    }

    /** Moves a file into a new folder .conflicts-resolved/<time>/, where the bridge and the apps ignore it. */
    private fun archive(tree: Uri, note: Note) {
        val source = document(tree, note.documentId)
        // The Mac may have imported it, or another device resolved it, in the meantime.
        if (children(tree, note.parentId).none { it.id == note.documentId }) return
        val parent = topFolder(tree, ARCHIVE)
        val folder = DocumentsContract.createDocument(resolver, parent, Document.MIME_TYPE_DIR, NoteLogic.timeStamp(Instant.now()))
            ?: throw IOException("Cannot create a folder")
        val moved = try {
            DocumentsContract.moveDocument(resolver, source, document(tree, note.parentId), folder)
        } catch (e: Exception) {
            null
        }
        if (moved != null) return
        // This storage cannot move files: copy, compare every byte, and only then remove the source.
        if (children(tree, note.parentId).none { it.id == note.documentId }) return
        val data = bytes(source)
        val copy = DocumentsContract.createDocument(resolver, folder, "application/octet-stream", note.fileName)
            ?: throw IOException("Cannot create the file")
        val stream = resolver.openOutputStream(copy, "w") ?: throw IOException("Cannot write the file")
        stream.use { it.write(data) }
        if (!bytes(copy).contentEquals(data) || !bytes(source).contentEquals(data)) throw IOException("The copy is not complete")
        if (!DocumentsContract.deleteDocument(resolver, source)) throw IOException("Cannot move the file")
    }

    private fun bytes(uri: Uri): ByteArray {
        val stream = resolver.openInputStream(uri) ?: throw IOException("Cannot open the file")
        return stream.use { it.readBytes() }
    }

    private companion object {
        const val ARCHIVE = ".conflicts-resolved"
    }

    private fun displayName(uri: Uri): String? {
        val cursor = resolver.query(uri, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null) ?: return null
        return cursor.use { if (it.moveToFirst()) it.getString(0) else null }
    }
}
