package com.kairose.notes

import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.glance.appwidget.updateAll
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext

data class RecentNote(val id: String, val title: String, val preview: String, val modified: Long)

sealed interface WidgetState {
    data object NoFolder : WidgetState
    data object Unavailable : WidgetState
    data class Ready(val notes: List<RecentNote>) : WidgetState
}

/**
 * The list for the widget. The date that counts is in each file's header, so a
 * private index of the dates, titles and previews saves reading every file.
 */
object RecentNotes {
    private class Item(val fileDate: Long, val size: Long, val note: RecentNote)

    private const val VERSION = 1
    private const val SHOWN = 20
    /** The app reads everything; the widget only catches up on this many files. */
    private const val MAX_READS = 200

    private val current = MutableStateFlow<WidgetState>(WidgetState.NoFolder)

    /** A widget that is already on screen follows this without a new load. */
    val state: StateFlow<WidgetState> = current

    /** Called by the app after each reload. A problem here must not disturb the app. */
    suspend fun publish(context: Context, tree: Uri, notes: List<Note>) {
        try {
            withContext(Dispatchers.IO) {
                val items = notes.filter { !it.isConflict && it.body != null }.map(::item)
                write(context, tree, items)
                current.value = ready(items)
            }
            NotesWidget().updateAll(context)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w("NotesSync", "The widget was not updated: ${e.javaClass.simpleName}")
        }
    }

    /** Called by the widget; lists the folder and reads files that are new or changed. */
    suspend fun load(context: Context) = withContext(Dispatchers.IO) {
        current.value = try {
            val tree = savedTree(context)
            if (tree == null) {
                WidgetState.NoFolder
            } else {
                val repository = NotesRepository(context.contentResolver)
                val index = read(context, tree)
                var reads = 0
                val items = repository.list(tree, emptyList()).notes.filter { !it.isConflict }.sortedByDescending { it.fileDate }.mapNotNull { note ->
                    val known = index[note.id]
                    when {
                        known != null && known.fileDate == note.fileDate && known.size == note.size -> known
                        reads++ < MAX_READS -> runCatching { item(repository.read(tree, note)) }.getOrDefault(known)
                        else -> known
                    }
                }
                write(context, tree, items)
                ready(items)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            WidgetState.Unavailable
        }
    }

    private fun item(note: Note) =
        Item(note.fileDate, note.size, RecentNote(note.id, note.title.take(200), NoteLogic.preview(note.title, note.body.orEmpty()), note.modified))

    private fun ready(items: List<Item>) =
        WidgetState.Ready(items.map { it.note }.sortedWith(compareByDescending<RecentNote> { it.modified }.thenBy { it.id }).take(SHOWN))

    private fun file(context: Context) = File(context.filesDir, "recent-index")

    @Synchronized
    private fun write(context: Context, tree: Uri, items: List<Item>) {
        val temp = File(context.filesDir, "recent-index.tmp")
        DataOutputStream(temp.outputStream().buffered()).use { out ->
            out.writeInt(VERSION)
            out.writeUTF(tree.toString())
            out.writeInt(items.size)
            for (item in items) {
                out.writeUTF(item.note.id)
                out.writeLong(item.fileDate)
                out.writeLong(item.size)
                out.writeUTF(item.note.title)
                out.writeUTF(item.note.preview)
                out.writeLong(item.note.modified)
            }
        }
        temp.renameTo(file(context))
    }

    @Synchronized
    private fun read(context: Context, tree: Uri): Map<String, Item> = try {
        DataInputStream(file(context).inputStream().buffered()).use { input ->
            if (input.readInt() != VERSION || input.readUTF() != tree.toString()) return emptyMap()
            List(input.readInt()) {
                val id = input.readUTF()
                val fileDate = input.readLong()
                val size = input.readLong()
                Item(fileDate, size, RecentNote(id, input.readUTF(), input.readUTF(), input.readLong()))
            }.associateBy { it.note.id }
        }
    } catch (e: Exception) {
        emptyMap() // missing or damaged: it is built again
    }
}
