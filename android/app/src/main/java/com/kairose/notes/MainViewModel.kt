package com.kairose.notes

import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

sealed interface Screen {
    data class Folder(val path: List<String>) : Screen
    data class Reader(val id: String) : Screen
    data object Conflicts : Screen
}

data class Editor(val note: Note?, val original: String)

/** Holds all state, so that it survives rotation. */
class MainViewModel(app: Application) : AndroidViewModel(app) {
    private val resolver = app.contentResolver
    private val repository = NotesRepository(resolver)
    private val settings = app.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private var refreshJob: Job? = null

    var tree by mutableStateOf<Uri?>(savedTree())
        private set
    var notes by mutableStateOf<List<Note>>(emptyList())
        private set
    var pending by mutableStateOf(0)
        private set
    var loading by mutableStateOf(false)
        private set
    var missingNotes by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var saving by mutableStateOf(false)
        private set
    var editor by mutableStateOf<Editor?>(null)
        private set
    var editorText by mutableStateOf("")
    var query by mutableStateOf("")

    /** A string resource to show in a dialog. */
    var message by mutableStateOf<Int?>(null)

    val screens = mutableStateListOf<Screen>(Screen.Folder(emptyList()))

    private fun savedTree(): Uri? {
        val saved = settings.getString("tree", null) ?: return null
        val uri = Uri.parse(saved)
        val allowed = resolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission && it.isWritePermission }
        return if (allowed) uri else null
    }

    fun choose(uri: Uri) {
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            resolver.takePersistableUriPermission(uri, flags)
        } catch (e: SecurityException) {
            message = R.string.read_error
            return
        }
        val old = tree
        if (old != null && old != uri) runCatching { resolver.releasePersistableUriPermission(old, flags) }
        settings.edit().putString("tree", uri.toString()).apply()
        tree = uri
        notes = emptyList()
        pending = 0
        query = ""
        screens.clear()
        screens.add(Screen.Folder(emptyList()))
        refresh()
    }

    fun refresh() {
        val folder = tree ?: return
        refreshJob?.cancel()
        refreshJob = viewModelScope.launch {
            loading = true
            try {
                val before = notes
                val listing = withContext(Dispatchers.IO) { repository.list(folder, before) }
                notes = listing.notes
                pending = listing.pending
                missingNotes = !listing.hasNotesFolder
                failed = false
                if (listing.notes.any { it.body == null }) {
                    notes = withContext(Dispatchers.IO) {
                        val filled = listing.notes.map { note ->
                            ensureActive()
                            // A file can vanish while Syncthing works; it is read again next time.
                            if (note.body != null) note else runCatching { repository.read(folder, note) }.getOrDefault(note)
                        }
                        repository.sort(filled)
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failed = true
            }
            loading = false
        }
    }

    fun open(screen: Screen) {
        screens.add(screen)
    }

    fun back() {
        if (screens.size > 1) {
            screens.removeAt(screens.size - 1)
        } else {
            query = ""
        }
    }

    fun edit(note: Note?) {
        // Keep the text as it was when editing began, even if the file changes.
        val original = NoteLogic.normalizeNewlines(note?.body.orEmpty()).trimEnd()
        editorText = original
        editor = Editor(note, original)
    }

    fun closeEditor() {
        editor = null
        editorText = ""
    }

    fun decide(editor: Editor): NoteLogic.SaveAction =
        NoteLogic.decideSave(editor.original, editorText, editor.note?.hash != null)

    fun save() {
        val folder = tree ?: return
        val current = editor ?: return
        if (saving) return
        val action = decide(current)
        saving = true
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    when (action) {
                        is NoteLogic.SaveAction.Unchanged -> Unit
                        is NoteLogic.SaveAction.Append -> repository.send(folder, action.text, current.note?.title.orEmpty(), current.note?.hash)
                        is NoteLogic.SaveAction.NewNote -> repository.send(folder, action.text, NoteLogic.firstLine(action.text), null)
                    }
                }
                message = when (action) {
                    is NoteLogic.SaveAction.Unchanged -> null
                    is NoteLogic.SaveAction.Append -> R.string.saved_append
                    is NoteLogic.SaveAction.NewNote -> R.string.saved_new
                }
                closeEditor()
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                message = R.string.save_failed
            } finally {
                saving = false
            }
        }
    }
}
