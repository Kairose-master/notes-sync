@file:OptIn(ExperimentalMaterial3Api::class)

package com.kairose.notes

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private fun time(millis: Long): String = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(millis))

@Composable
private fun origin(note: Note): String {
    val (date, device) = ConflictLogic.origin(note.fileName) ?: return stringResource(R.string.conflict_modified, time(note.modified))
    return stringResource(R.string.conflict_from, date, device)
}

@Composable
fun ConflictsScreen(model: MainViewModel) {
    Scaffold(
        topBar = {
            TopAppBar(title = { Title(stringResource(R.string.conflicts)) }, navigationIcon = { BackButton { model.back() } })
        },
    ) { padding ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
            item { Notice(stringResource(if (model.conflicts.isEmpty()) R.string.conflict_none else R.string.conflicts_text)) }
            items(model.conflicts, key = { it.id }) { conflict ->
                val place = if (conflict.inInbox) stringResource(R.string.conflict_inbox) else conflict.copy.folder.joinToString(SEPARATOR)
                ListItem(
                    headlineContent = { Title(conflict.copy.title.ifBlank { stringResource(R.string.untitled) }) },
                    supportingContent = {
                        Column {
                            Title(origin(conflict.copy))
                            if (place.isNotEmpty()) Title(place)
                        }
                    },
                    modifier = Modifier.clickable { model.open(Screen.Resolve(conflict.id)) },
                )
            }
        }
    }
}

@Composable
fun ResolveScreen(model: MainViewModel, id: String) {
    val merge = model.merge
    val conflict = merge?.conflict ?: model.conflicts.firstOrNull { it.id == id }
    var discard by rememberSaveable { mutableStateOf(false) }
    var lines by remember { mutableStateOf<List<ConflictLogic.Line>?>(null) }
    LaunchedEffect(conflict) {
        val original = conflict?.original?.body
        val copy = conflict?.copy?.body
        lines = if (original == null || copy == null) null else withContext(Dispatchers.Default) { ConflictLogic.diff(original, copy) }
    }
    val leaveMerge = {
        if (!model.saving) {
            if (model.mergeText == merge?.start) model.closeMerge() else discard = true
        }
    }
    BackHandler(enabled = merge != null) { leaveMerge() }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Title(conflict?.copy?.title ?: stringResource(R.string.conflicts)) },
                navigationIcon = { BackButton { if (merge != null) leaveMerge() else model.back() } },
                actions = {
                    if (merge != null) {
                        TextButton(
                            onClick = { model.resolve(merge.conflict, ConflictLogic.Choice.MERGE, model.mergeText) },
                            enabled = !model.saving && model.mergeText.isNotBlank(),
                        ) { Text(stringResource(R.string.conflict_save_merged)) }
                    }
                },
            )
        },
    ) { padding ->
        if (merge != null) {
            Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()) {
                TextField(model.mergeText, { model.mergeText = it }, Modifier.fillMaxWidth().weight(1f), readOnly = model.saving)
                Notice(stringResource(R.string.conflict_merge_hint))
            }
        } else if (conflict == null) {
            Column(Modifier.padding(padding)) { if (!model.loading) Notice(stringResource(R.string.note_gone)) }
        } else {
            Comparison(model, conflict, lines, padding) { model.startMerge(conflict) }
        }
    }

    if (discard) {
        AlertDialog(
            onDismissRequest = { discard = false },
            text = { Text(stringResource(R.string.discard_question)) },
            confirmButton = {
                TextButton(onClick = {
                    discard = false
                    model.closeMerge()
                }) { Text(stringResource(R.string.discard)) }
            },
            dismissButton = { TextButton(onClick = { discard = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

@Composable
private fun Comparison(
    model: MainViewModel,
    conflict: Conflict,
    lines: List<ConflictLogic.Line>?,
    padding: PaddingValues,
    onMerge: () -> Unit,
) {
    val original = conflict.original
    val enabled = conflict.ready && !model.saving
    LazyColumn(
        Modifier.fillMaxSize().padding(padding),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (!conflict.ready && !model.loading) {
            item { Text(stringResource(R.string.conflict_unreadable), color = MaterialTheme.colorScheme.error) }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                @Composable
                fun choose(label: Int, choice: ConflictLogic.Choice) =
                    OutlinedButton({ model.resolve(conflict, choice) }, Modifier.fillMaxWidth(), enabled) { Text(stringResource(label)) }
                if (conflict.identical) {
                    Text(stringResource(R.string.conflict_same))
                    Button({ model.resolve(conflict, ConflictLogic.Choice.KEEP_ORIGINAL) }, Modifier.fillMaxWidth(), enabled) {
                        Text(stringResource(R.string.conflict_archive))
                    }
                } else {
                    choose(if (original == null) R.string.conflict_archive else R.string.conflict_keep_original, ConflictLogic.Choice.KEEP_ORIGINAL)
                    choose(R.string.conflict_keep_copy, ConflictLogic.Choice.KEEP_CONFLICT)
                    if (original != null) choose(R.string.conflict_keep_both, ConflictLogic.Choice.KEEP_BOTH)
                    Button(onMerge, Modifier.fillMaxWidth(), enabled) { Text(stringResource(R.string.conflict_merge)) }
                    Text(
                        stringResource(R.string.conflict_explain),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        }
        if (lines != null && !conflict.identical) {
            item {
                Text(stringResource(R.string.conflict_diff), style = MaterialTheme.typography.titleMedium)
                Text(stringResource(R.string.conflict_diff_legend), style = MaterialTheme.typography.bodySmall)
            }
            items(lines.filter { it.side != ConflictLogic.Side.BOTH || it.text.isNotBlank() }) { DiffLine(it) }
        }
        item {
            if (original == null) Text(stringResource(R.string.conflict_no_original))
            else Version(R.string.conflict_side_original, stringResource(R.string.conflict_modified, time(original.modified)), original.body)
        }
        item { Version(R.string.conflict_side_copy, origin(conflict.copy), conflict.copy.body) }
    }
}

@Composable
private fun DiffLine(line: ConflictLogic.Line) {
    val colors = MaterialTheme.colorScheme
    val (sign, background, color) = when (line.side) {
        ConflictLogic.Side.BOTH -> Triple("  ", Color.Transparent, colors.onSurfaceVariant)
        ConflictLogic.Side.ORIGINAL -> Triple("− ", colors.errorContainer, colors.onErrorContainer)
        ConflictLogic.Side.CONFLICT -> Triple("+ ", colors.primaryContainer, colors.onPrimaryContainer)
    }
    Text(
        sign + line.text,
        modifier = Modifier.fillMaxWidth().background(background).padding(horizontal = 6.dp, vertical = 2.dp),
        color = color,
        fontFamily = FontFamily.Monospace,
        style = MaterialTheme.typography.bodySmall,
    )
}

@Composable
private fun Version(label: Int, details: String, body: String?) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(stringResource(label), style = MaterialTheme.typography.titleMedium)
            Text(details, style = MaterialTheme.typography.bodySmall)
            SelectionContainer { Text(body ?: stringResource(R.string.note_unreadable)) }
        }
    }
}
