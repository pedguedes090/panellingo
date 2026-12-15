package com.pedguedes.panellingo.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val Ink = Color(0xFF1B1B1F)
private val Paper = Color(0xFFFDFCF8)
private val Accent = Color(0xFF2F6F6B)

private val colours = lightColorScheme(
    primary = Accent,
    onPrimary = Color.White,
    secondary = Color(0xFF6B5B3E),
    background = Paper,
    onBackground = Ink,
    surface = Paper,
    onSurface = Ink,
)

@Composable
fun PanellingoTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = colours, content = content)
}
