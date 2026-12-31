@file:OptIn(ExperimentalMaterial3Api::class)

package com.kairose.notes

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.text.Collator
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

internal const val SEPARATOR = " › "

@Composable
fun WelcomeScreen(onPick: () -> Unit) {
    Scaffold { padding ->
        Column(
            modifier = Modifier.fillMaxSize().padding(padding).padding(32.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(stringResource(R.string.welcome_title), style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.welcome_text), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Spacer(Modifier.height(24.dp))
            Button(onClick = onPick) { Text(stringResource(R.string.choose_folder)) }
        }
    }
}

@Composable
internal fun BackButton(onClick: () -> Unit) {
    IconButton(onClick = onClick) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back)) }
}

@Composable
internal fun Title(text: String) {
    Text(text, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
fun FolderScreen(model: MainViewModel, path: List<String>, onPick: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<Pair<Note, TextSearch.Hit>>?>(null) }
    val query = model.query.trim()
    val notes = model.notes
    val filter = model.searchFolder
    val folders = remember(notes) { TextSearch.folders(notes.map { it.folder }) }
    LaunchedEffect(query, notes, filter) {
        if (query.isEmpty()) {
            results = null
        } else {
            delay(200)
            results = withContext(Dispatchers.Default) {
                val terms = TextSearch.terms(query)
                notes.mapNotNull { note ->
                    ensureActive()
                    if (!TextSearch.inFolder(note.folder, filter)) return@mapNotNull null
                    TextSearch.search(note.title, note.body.orEmpty(), terms)?.let { Pair(note, it) }
                }
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Title(path.lastOrNull() ?: stringResource(R.string.notes)) },
                navigationIcon = { if (path.isNotEmpty()) BackButton { model.back() } },
                actions = {
                    IconButton(onClick = { model.refresh() }) { Icon(Icons.Filled.Refresh, stringResource(R.string.refresh)) }
                    Box {
                        IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, stringResource(R.string.more)) }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.change_folder)) },
                                onClick = {
                                    menu = false
                                    onPick()
                                },
                            )
                        }
                    }
                },
            )
        },
        floatingActionButton = {
            ExtendedFloatingActionButton(
                text = { Text(stringResource(R.string.new_note)) },
                icon = { Icon(Icons.Filled.Add, null) },
                onClick = { model.edit(null) },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            OutlinedTextField(
                value = model.query,
                onValueChange = { model.query = it },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                placeholder = { Text(stringResource(R.string.search)) },
                leadingIcon = { Icon(Icons.Filled.Search, null) },
                trailingIcon = {
                    if (model.query.isNotEmpty()) {
                        IconButton(onClick = { model.query = "" }) { Icon(Icons.Filled.Clear, stringResource(R.string.clear)) }
                    }
                },
                singleLine = true,
                shape = MaterialTheme.shapes.extraLarge,
            )
            if (query.isNotEmpty()) FolderFilter(folders, filter) { model.searchFolder = it }
            PullToRefreshBox(isRefreshing = model.loading, onRefresh = { model.refresh() }, modifier = Modifier.fillMaxSize()) {
                // The space at the end keeps the last note clear of the button.
                LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                    if (query.isEmpty()) {
                        browse(model, path)
                    } else {
                        val found = results
                        if (found != null && found.isEmpty()) item { Notice(stringResource(R.string.no_results)) }
                        items(found.orEmpty(), key = { it.first.id }) { (note, hit) ->
                            NoteRow(note, showFolder = true, hit = hit) { model.open(Screen.Reader(note.id)) }
                        }
                    }
                }
            }
        }
    }
}

private fun LazyListScope.browse(model: MainViewModel, path: List<String>) {
    if (model.failed) item { Notice(stringResource(R.string.read_error), MaterialTheme.colorScheme.error) }
    if (model.missingNotes) item { Notice(stringResource(R.string.missing_notes)) }
    if (model.pending > 0) item { Notice(stringResource(R.string.pending, model.pending), MaterialTheme.colorScheme.primary) }
    if (path.isNotEmpty()) item { Notice(path.joinToString(SEPARATOR)) }

    val conflicts = model.conflicts.size
    if (path.isEmpty() && conflicts > 0) {
        item {
            ListItem(
                headlineContent = { Text(stringResource(R.string.conflicts)) },
                leadingContent = { Icon(Icons.Filled.Warning, null, tint = MaterialTheme.colorScheme.error) },
                trailingContent = { Badge { Text(conflicts.toString()) } },
                modifier = Modifier.clickable { model.open(Screen.Conflicts) },
            )
        }
    }

    val current = model.notes.filter { !it.isConflict }
    val collator = Collator.getInstance()
    val folders = current
        .filter { it.folder.size > path.size && it.folder.subList(0, path.size) == path }
        .groupingBy { it.folder[path.size] }.eachCount().toList()
        .sortedWith { a, b -> collator.compare(a.first, b.first) }
    if (folders.isNotEmpty()) {
        item { SectionTitle(stringResource(R.string.folders)) }
        items(folders, key = { "folder/" + it.first }) { folder ->
            ListItem(
                headlineContent = { Text(folder.first) },
                leadingContent = { Icon(painterResource(R.drawable.ic_folder), null, tint = MaterialTheme.colorScheme.primary) },
                trailingContent = { Text(folder.second.toString()) },
                modifier = Modifier.clickable { model.open(Screen.Folder(path + folder.first)) },
            )
        }
    }

    val here = current.filter { it.folder == path }
    if (here.isNotEmpty()) {
        item { SectionTitle(stringResource(R.string.notes)) }
        items(here, key = { "note/" + it.id }) { note ->
            NoteRow(note, showFolder = false) { model.open(Screen.Reader(note.id)) }
        }
    }
    if (model.notes.isEmpty() && !model.loading && !model.failed && !model.missingNotes) {
        item { Notice(stringResource(R.string.no_notes)) }
    }
}

@Composable
internal fun Notice(text: String, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(
        text,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        color = color,
        style = MaterialTheme.typography.bodyMedium,
    )
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp),
        color = MaterialTheme.colorScheme.primary,
        style = MaterialTheme.typography.titleSmall,
    )
}

@Composable
private fun NoteRow(note: Note, showFolder: Boolean, hit: TextSearch.Hit? = null, onClick: () -> Unit) {
    val untitled = stringResource(R.string.untitled)
    val conflict = stringResource(R.string.conflict)
    val details = listOfNotNull(
        if (note.modified > 0) DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(note.modified)) else null,
        if (note.isConflict) conflict else null,
        if (showFolder && note.folder.isNotEmpty()) note.folder.joinToString(SEPARATOR) else null,
    ).joinToString("  ·  ")
    ListItem(
        headlineContent = {
            if (hit == null || hit.title.isBlank()) Title(note.title.ifBlank { untitled })
            else Text(highlighted(hit.title, hit.titleSpans), maxLines = 1, overflow = TextOverflow.Ellipsis)
        },
        supportingContent = {
            Column {
                if (hit != null && hit.snippet.isNotBlank()) {
                    Text(highlighted(hit.snippet, hit.snippetSpans), maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Title(details)
            }
        },
        modifier = Modifier.clickable(onClick = onClick),
    )
}

@Composable
private fun highlighted(text: String, spans: List<TextSearch.Span>): AnnotatedString {
    val style = SpanStyle(
        color = MaterialTheme.colorScheme.onPrimaryContainer,
        background = MaterialTheme.colorScheme.primaryContainer,
        fontWeight = FontWeight.Bold,
    )
    return buildAnnotatedString {
        append(text)
        for (span in spans) addStyle(style, span.start, span.end)
    }
}

@Composable
private fun FolderFilter(folders: List<List<String>>, selected: List<String>, onSelect: (List<String>) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val all = stringResource(R.string.all_folders)
    Box(Modifier.padding(horizontal = 16.dp)) {
        FilterChip(
            selected = selected.isNotEmpty(),
            onClick = { open = true },
            label = { Title(if (selected.isEmpty()) all else selected.joinToString(SEPARATOR)) },
            leadingIcon = { Icon(painterResource(R.drawable.ic_folder), null) },
            trailingIcon = { Icon(Icons.Filled.ArrowDropDown, null) },
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (folder in listOf(emptyList<String>()) + folders) {
                DropdownMenuItem(
                    text = { Text(if (folder.isEmpty()) all else folder.joinToString(SEPARATOR)) },
                    onClick = {
                        open = false
                        onSelect(folder)
                    },
                )
            }
        }
    }
}

@Composable
fun ReaderScreen(model: MainViewModel, id: String) {
    val note = model.notes.firstOrNull { it.id == id }
    val body = note?.body
    val blocks = remember(body) { Markdown.blocks(body.orEmpty()) }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Title(note?.title.orEmpty()) },
                navigationIcon = { BackButton { model.back() } },
                actions = {
                    IconButton(onClick = { model.edit(note) }, enabled = body != null) {
                        Icon(Icons.Filled.Edit, stringResource(R.string.edit))
                    }
                },
            )
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = model.loading,
            onRefresh = { model.refresh() },
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (note != null) {
                    item {
                        Text(
                            note.folder.joinToString(SEPARATOR),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                    if (note.isConflict) item { Text(stringResource(R.string.conflict_copy), color = MaterialTheme.colorScheme.error) }
                    if (body == null && !model.loading) item { Text(stringResource(R.string.note_unreadable)) }
                    items(blocks) { block -> SelectionContainer { MarkdownBlock(block) } }
                } else if (!model.loading) {
                    item { Text(stringResource(R.string.note_gone)) }
                }
            }
        }
    }
}

@Composable
fun EditorScreen(model: MainViewModel, editor: Editor) {
    var confirm by remember { mutableStateOf(false) }
    val action = model.decide(editor)

    fun leave() {
        if (model.saving) return
        if (model.editorText == editor.original) {
            model.closeEditor()
        } else {
            confirm = true
        }
    }
    BackHandler { leave() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Title(stringResource(if (editor.note == null) R.string.new_note else R.string.edit)) },
                navigationIcon = { BackButton { leave() } },
                actions = {
                    TextButton(onClick = { model.save() }, enabled = !model.saving && action != NoteLogic.SaveAction.Unchanged) {
                        Text(stringResource(R.string.save))
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()) {
            TextField(
                value = model.editorText,
                onValueChange = { model.editorText = it },
                modifier = Modifier.fillMaxWidth().weight(1f),
                readOnly = model.saving,
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = Color.Transparent,
                    unfocusedContainerColor = Color.Transparent,
                    focusedIndicatorColor = Color.Transparent,
                    unfocusedIndicatorColor = Color.Transparent,
                ),
            )
            HorizontalDivider()
            val hint = when {
                editor.note == null -> R.string.hint_new
                action is NoteLogic.SaveAction.Append -> R.string.hint_append
                action is NoteLogic.SaveAction.NewNote -> R.string.hint_changed
                else -> R.string.hint_unchanged
            }
            Notice(stringResource(hint))
        }
    }

    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            text = { Text(stringResource(R.string.discard_question)) },
            confirmButton = { TextButton(onClick = { model.closeEditor() }) { Text(stringResource(R.string.discard)) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}
