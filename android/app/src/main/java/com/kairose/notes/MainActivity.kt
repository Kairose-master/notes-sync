package com.kairose.notes

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect

class MainActivity : ComponentActivity() {
    private val model: MainViewModel by viewModels()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        WidgetLink.from(intent)?.let(model::follow)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        // After a rotation or a restart, the same intent arrives again.
        if (savedInstanceState == null) WidgetLink.from(intent)?.let(model::follow)
        setContent {
            NotesTheme {
                Surface(color = MaterialTheme.colorScheme.background) { App(model) }
            }
        }
    }
}

private val LightColors = lightColorScheme(
    primary = Color(0xFF006B5E),
    onPrimary = Color.White,
    primaryContainer = Color(0xFF9EF2E1),
    onPrimaryContainer = Color(0xFF00201B),
)
private val DarkColors = darkColorScheme(
    primary = Color(0xFF82D5C6),
    onPrimary = Color(0xFF003730),
    primaryContainer = Color(0xFF005046),
    onPrimaryContainer = Color(0xFF9EF2E1),
)

@Composable
private fun NotesTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val context = LocalContext.current
    val colors = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
    } else {
        if (dark) DarkColors else LightColors
    }
    MaterialTheme(colorScheme = colors, content = content)
}

@Composable
private fun App(model: MainViewModel) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) model.choose(uri)
    }
    val pick: () -> Unit = {
        // Opens the picker at the usual place if that folder exists.
        val start = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:NotesSync")
        try {
            picker.launch(start)
        } catch (e: ActivityNotFoundException) {
            model.message = R.string.no_picker
        }
    }

    LifecycleEventEffect(Lifecycle.Event.ON_START) { model.refresh() }
    BackHandler(enabled = model.screens.size > 1 || model.query.isNotEmpty()) { model.back() }

    // Remembers the scroll position of each screen.
    val saved = rememberSaveableStateHolder()
    val editor = model.editor
    val screen = model.screens.last()
    if (model.tree == null) {
        WelcomeScreen(pick)
    } else if (editor != null) {
        EditorScreen(model, editor)
    } else {
        saved.SaveableStateProvider(screen.toString()) {
            when (screen) {
                is Screen.Folder -> FolderScreen(model, screen.path, pick)
                is Screen.Reader -> ReaderScreen(model, screen.id)
                is Screen.Conflicts -> ConflictsScreen(model)
                is Screen.Resolve -> ResolveScreen(model, screen.id)
            }
        }
    }

    val message = model.message
    if (message != null) {
        AlertDialog(
            onDismissRequest = { model.message = null },
            confirmButton = { TextButton(onClick = { model.message = null }) { Text(stringResource(R.string.ok)) } },
            text = { Text(stringResource(message)) },
        )
    }
}
