package com.pedguedes.panellingo.ui

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.core.content.IntentCompat
import androidx.lifecycle.viewmodel.compose.viewModel
import com.pedguedes.panellingo.PanellingoApplication
import com.pedguedes.panellingo.ui.share.ShareScreen
import com.pedguedes.panellingo.ui.share.ShareViewModel
import com.pedguedes.panellingo.ui.theme.PanellingoTheme

/**
 * `ACTION_SEND` / `ACTION_SEND_MULTIPLE` target for images. Decodes, OCRs, translates and paints
 * the overlay; nothing is uploaded anywhere.
 */
class ShareActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uris = imageUris(intent)
        if (uris.isEmpty()) {
            finish()
            return
        }
        val container = (application as PanellingoApplication).container
        setContent {
            PanellingoTheme {
                val viewModel: ShareViewModel = viewModel(factory = ShareViewModel.factory(uris, container))
                ShareScreen(viewModel = viewModel, onClose = { finish() })
            }
        }
    }

    private fun imageUris(intent: Intent?): List<Uri> {
        if (intent == null) return emptyList()
        val uris = when (intent.action) {
            Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(
                intent,
                Intent.EXTRA_STREAM,
                Uri::class.java,
            ).orEmpty()

            Intent.ACTION_SEND -> listOfNotNull(
                IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java),
            )

            else -> emptyList()
        }
        return uris.filter { it.scheme == "content" || it.scheme == "file" }
    }
}
