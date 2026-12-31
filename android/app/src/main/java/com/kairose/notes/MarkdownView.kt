package com.kairose.notes

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp

@Composable
fun MarkdownBlock(block: Markdown.Block) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val panel = MaterialTheme.colorScheme.surfaceVariant
    val body = MaterialTheme.typography.bodyLarge
    when (block) {
        is Markdown.Block.Heading -> Text(
            styled(block.text),
            modifier = Modifier.padding(top = 4.dp).semantics { heading() },
            fontWeight = FontWeight.Bold,
            style = when (block.level) {
                1 -> MaterialTheme.typography.headlineSmall
                2 -> MaterialTheme.typography.titleLarge
                else -> MaterialTheme.typography.titleMedium
            },
        )
        is Markdown.Block.Paragraph -> Text(styled(block.text), style = body)
        is Markdown.Block.Item -> Row(
            modifier = Modifier.padding(start = (minOf(block.indent, 12) * 8).dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val checked = block.checked
            if (checked == null) {
                Text(block.marker, color = muted, style = body)
            } else {
                val label = stringResource(if (checked) R.string.done else R.string.not_done)
                Text(
                    if (checked) "☑" else "☐",
                    modifier = Modifier.semantics { contentDescription = label },
                    color = if (checked) MaterialTheme.colorScheme.primary else muted,
                    style = body,
                )
            }
            Text(styled(block.text), style = body)
        }
        is Markdown.Block.Quote -> Text(
            styled(block.text),
            modifier = Modifier.fillMaxWidth().background(panel, MaterialTheme.shapes.small).padding(12.dp),
            color = muted,
            style = body,
        )
        is Markdown.Block.Code -> Text(
            block.text,
            modifier = Modifier.fillMaxWidth().background(panel, MaterialTheme.shapes.small)
                .horizontalScroll(rememberScrollState()).padding(12.dp),
            fontFamily = FontFamily.Monospace,
            softWrap = false,
            style = MaterialTheme.typography.bodyMedium,
        )
        is Markdown.Block.Table -> Table(block.rows)
        is Markdown.Block.Rule -> HorizontalDivider()
    }
}

@Composable
private fun Table(rows: List<List<String>>) {
    val columns = rows.maxOf { it.size }
    Column(Modifier.horizontalScroll(rememberScrollState())) {
        rows.forEachIndexed { index, row ->
            Row(Modifier.padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                for (column in 0 until columns) {
                    Text(
                        styled(row.getOrElse(column) { "" }),
                        modifier = Modifier.width(140.dp),
                        fontWeight = if (index == 0) FontWeight.Bold else FontWeight.Normal,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }
            HorizontalDivider(Modifier.width((columns * 152).dp))
        }
    }
}

@Composable
private fun styled(text: String): AnnotatedString =
    render(text, MaterialTheme.colorScheme.primary, MaterialTheme.colorScheme.surfaceVariant)

private val LINKS = listOf("https://", "http://", "mailto:", "tel:")

private fun render(text: String, linkColor: Color, codeColor: Color): AnnotatedString = buildAnnotatedString {
    for (run in Markdown.inline(text)) {
        val link = run.link
        val isLink = link != null && LINKS.any { link.startsWith(it) }
        if (link != null && isLink) {
            pushLink(LinkAnnotation.Url(link, TextLinkStyles(SpanStyle(color = linkColor, textDecoration = TextDecoration.Underline))))
        }
        pushStyle(
            SpanStyle(
                fontWeight = if (run.bold) FontWeight.Bold else null,
                fontStyle = if (run.italic) FontStyle.Italic else null,
                fontFamily = if (run.code) FontFamily.Monospace else null,
                background = if (run.code) codeColor else Color.Unspecified,
                textDecoration = if (run.strike) TextDecoration.LineThrough else null,
            )
        )
        append(run.text)
        pop()
        if (isLink) pop()
    }
}
