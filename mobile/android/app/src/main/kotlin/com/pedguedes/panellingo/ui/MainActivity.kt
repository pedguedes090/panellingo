package com.pedguedes.panellingo.ui

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.pedguedes.panellingo.PanellingoApplication
import com.pedguedes.panellingo.data.export.ExportFormat
import com.pedguedes.panellingo.ui.theme.PanellingoTheme

/** Home screen: works fully offline; the server block is optional synchronisation. */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val container = (application as PanellingoApplication).container
        setContent {
            PanellingoTheme {
                val viewModel: MainViewModel = viewModel(factory = MainViewModel.factory(container))
                MainScreen(viewModel)
            }
        }
    }
}

@Composable
fun MainScreen(viewModel: MainViewModel) {
    val state by viewModel.state.collectAsState()

    val jsonlTarget = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(ExportFormat.JSONL.mimeType),
    ) { uri -> if (uri != null) viewModel.exportLocal(uri, ExportFormat.JSONL) }

    val cocoTarget = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(ExportFormat.COCO.mimeType),
    ) { uri -> if (uri != null) viewModel.exportLocal(uri, ExportFormat.COCO) }

    val serverJsonlTarget = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument(ExportFormat.JSONL.mimeType),
    ) { uri -> if (uri != null) viewModel.exportServer(uri, ExportFormat.JSONL) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("Panellingo", style = MaterialTheme.typography.headlineSmall)
        Text(
            "Share a page from a reader or the gallery to Panellingo and the overlay is drawn on " +
                "the device: ML Kit OCR, ML Kit translation, local translation memory.",
            style = MaterialTheme.typography.bodySmall,
        )

        OutlinedTextField(
            value = state.serverUrl,
            onValueChange = viewModel::setServerUrl,
            label = { Text("Server URL (optional)") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = state.seriesId,
            onValueChange = viewModel::setSeriesId,
            label = { Text("Series id (scopes the memory and glossary)") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = state.targetLanguage,
            onValueChange = viewModel::setTargetLanguage,
            label = { Text("Target language") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = viewModel::saveSettings) { Text("Save") }
            OutlinedButton(onClick = viewModel::ping) { Text("Ping") }
        }

        if (state.busy) {
            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
        }
        Text(
            text = "${state.segmentCount} lines in the local memory",
            style = MaterialTheme.typography.bodySmall,
        )

        Text("Translation memory", style = MaterialTheme.typography.titleSmall)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = viewModel::pull) { Text("Pull") }
            OutlinedButton(onClick = viewModel::push) { Text("Push edits") }
            OutlinedButton(onClick = viewModel::toggleEvents) {
                Text(if (state.listening) "Stop events" else "Listen")
            }
        }

        Text("Export", style = MaterialTheme.typography.titleSmall)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { jsonlTarget.launch("pairs.jsonl") }) { Text("JSONL") }
            OutlinedButton(onClick = { cocoTarget.launch("coco.json") }) { Text("COCO") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { serverJsonlTarget.launch("pairs-server.jsonl") }) {
                Text("Server JSONL")
            }
        }

        Text(state.status, style = MaterialTheme.typography.bodySmall)
    }
}
