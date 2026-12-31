package com.kairose.notes

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle

/** What a tap in the widget opens. */
sealed interface WidgetLink {
    data object New : WidgetLink
    data class Open(val id: String) : WidgetLink

    fun intent(context: Context): Intent {
        // Different data keeps the intents of different notes apart.
        val uri = Uri.Builder().scheme("notessync").authority(if (this is Open) "note" else "new")
        if (this is Open) uri.appendQueryParameter("id", id)
        return Intent(context, MainActivity::class.java).setAction(ACTION).setData(uri.build())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    }

    companion object {
        private const val ACTION = "com.kairose.notes.OPEN"

        fun from(intent: Intent?): WidgetLink? {
            val uri = intent?.takeIf { it.action == ACTION }?.data ?: return null
            if (uri.scheme != "notessync") return null
            return if (uri.authority == "new") New else uri.getQueryParameter("id")?.let(::Open)
        }
    }
}

class NotesWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = NotesWidget()
}

class NotesWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        RecentNotes.load(context)
        provideContent {
            val state by RecentNotes.state.collectAsState()
            GlanceTheme { Content(state) }
        }
    }
}

@Composable
private fun Content(state: WidgetState) {
    val context = LocalContext.current
    val app = actionStartActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    Column(
        GlanceModifier.fillMaxSize().appWidgetBackground().background(GlanceTheme.colors.widgetBackground)
            .cornerRadius(16.dp).padding(12.dp),
    ) {
        Row(GlanceModifier.fillMaxWidth().padding(bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                context.getString(R.string.widget_name),
                modifier = GlanceModifier.defaultWeight().clickable(app),
                style = TextStyle(color = GlanceTheme.colors.primary, fontSize = 16.sp, fontWeight = FontWeight.Bold),
                maxLines = 1,
            )
            if (state !is WidgetState.NoFolder) {
                Box(
                    GlanceModifier.size(48.dp).clickable(actionStartActivity(WidgetLink.New.intent(context))),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        GlanceModifier.size(36.dp).cornerRadius(18.dp).background(GlanceTheme.colors.primaryContainer),
                        contentAlignment = Alignment.Center,
                    ) {
                        Image(
                            ImageProvider(R.drawable.ic_add),
                            contentDescription = context.getString(R.string.new_note),
                            modifier = GlanceModifier.size(24.dp),
                            colorFilter = ColorFilter.tint(GlanceTheme.colors.onPrimaryContainer),
                        )
                    }
                }
            }
        }
        when {
            state is WidgetState.Ready && state.notes.isNotEmpty() -> LazyColumn(GlanceModifier.fillMaxSize()) {
                items(state.notes) { NoteItem(it) }
            }
            else -> {
                val hint = when (state) {
                    is WidgetState.NoFolder -> R.string.widget_choose
                    is WidgetState.Unavailable -> R.string.widget_unavailable
                    is WidgetState.Ready -> R.string.no_notes
                }
                Box(GlanceModifier.fillMaxSize().clickable(app), contentAlignment = Alignment.Center) {
                    Text(context.getString(hint), style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 14.sp))
                }
            }
        }
    }
}

@Composable
private fun NoteItem(note: RecentNote) {
    val context = LocalContext.current
    Column(
        GlanceModifier.fillMaxWidth().padding(vertical = 6.dp).clickable(actionStartActivity(WidgetLink.Open(note.id).intent(context))),
    ) {
        Text(
            note.title.ifBlank { context.getString(R.string.untitled) },
            style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 14.sp, fontWeight = FontWeight.Medium),
            maxLines = 1,
        )
        if (note.preview.isNotEmpty()) {
            Text(note.preview, style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 12.sp), maxLines = 1)
        }
    }
}
