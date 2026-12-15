package com.pedguedes.panellingo.ui.share

import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.ui.overlay.RegionOverlay

/**
 * Result screen of the share target: the image with its translation overlay, a show/hide toggle and
 * a close action. Long-pressing a bubble opens the editor and stores a `confirmed` translation.
 */
@Composable
fun ShareScreen(viewModel: ShareViewModel, onClose: () -> Unit) {
    val state by viewModel.state.collectAsState()
    var editing by remember { mutableStateOf<Pair<Int, Region>?>(null) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            TextButton(onClick = onClose) { Text("Close") }
            Button(onClick = viewModel::toggleTranslations) {
                Text(if (state.showTranslations) "Hide overlay" else "Show overlay")
            }
            Column(modifier = Modifier.padding(start = 4.dp)) {
                Text(
                    text = "OCR ${state.ocrEngine.ifBlank { "—" }} · MT ${state.translator.ifBlank { "—" }}",
                    style = MaterialTheme.typography.labelSmall,
                )
                Text(
                    text = "reused ${state.reused} · new ${state.translated}",
                    style = MaterialTheme.typography.labelSmall,
                )
            }
        }

        state.message?.let { message ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(message, style = MaterialTheme.typography.bodySmall)
                TextButton(onClick = viewModel::dismissMessage) { Text("ok") }
            }
        }

        if (state.loading) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                CircularProgressIndicator()
                Text("Reading the page…", style = MaterialTheme.typography.bodySmall)
            }
        }

        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            itemsIndexed(state.pages) { index, page ->
                PageCard(
                    page = page,
                    showTranslations = state.showTranslations,
                    onEdit = { region -> editing = index to region },
                )
            }
        }
    }

    editing?.let { (pageIndex, region) ->
        EditTranslationDialog(
            region = region,
            onDismiss = { editing = null },
            onConfirm = { text ->
                viewModel.editRegion(pageIndex, region, text)
                editing = null
            },
        )
    }
}

@Composable
private fun PageCard(
    page: ShareViewModel.Page,
    showTranslations: Boolean,
    onEdit: (Region) -> Unit,
) {
    Card(modifier = Modifier.fillMaxWidth()) {
        val bitmap = page.bitmap
        if (bitmap == null) {
            Text(
                text = page.error ?: "No page",
                modifier = Modifier.padding(12.dp),
                color = MaterialTheme.colorScheme.error,
            )
            return@Card
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(bitmap.width.toFloat() / bitmap.height.toFloat()),
        ) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "Shared page",
                contentScale = ContentScale.FillBounds,
                modifier = Modifier.fillMaxSize(),
            )
            RegionOverlay(
                regions = page.result?.regions.orEmpty(),
                showTranslations = showTranslations,
                modifier = Modifier.fillMaxSize(),
                onEdit = onEdit,
            )
        }
    }
}

@Composable
private fun EditTranslationDialog(region: Region, onDismiss: () -> Unit, onConfirm: (String) -> Unit) {
    var text by remember(region.id, region.version) { mutableStateOf(region.translation) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Edit translation") },
        text = {
            Column {
                Text(region.source, style = MaterialTheme.typography.bodySmall)
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = false,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(text.trim()) }, enabled = text.isNotBlank()) { Text("Save") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** The share intent can carry one image or many; both become a flat list of pages. */
fun shareUris(uri: Uri?): List<Uri> = listOfNotNull(uri)
