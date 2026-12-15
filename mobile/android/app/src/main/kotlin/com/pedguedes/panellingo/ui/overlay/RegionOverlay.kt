package com.pedguedes.panellingo.ui.overlay

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.pedguedes.panellingo.core.color.Palette
import com.pedguedes.panellingo.core.model.Alignment as BubbleAlignment
import com.pedguedes.panellingo.core.model.PixelRect
import com.pedguedes.panellingo.core.model.Region
import com.pedguedes.panellingo.core.model.SegmentStatus

/**
 * Paints every region over the page image. The box comes from the server convention
 * (`x`/`y`/`w`/`h` normalised plus `angle` in degrees, rotated about the centre), so a tilted scan
 * keeps its bubbles on the letters. Vertical regions are drawn character by character, which is how
 * manga columns read.
 */
@Composable
fun RegionOverlay(
    regions: List<Region>,
    showTranslations: Boolean,
    modifier: Modifier = Modifier,
    onEdit: (Region) -> Unit = {},
) {
    BoxWithConstraints(modifier) {
        if (!showTranslations) return@BoxWithConstraints
        val width = constraints.maxWidth.toFloat()
        val height = constraints.maxHeight.toFloat()
        if (width <= 0f || height <= 0f) return@BoxWithConstraints
        regions.forEach { region ->
            if (region.translation.isBlank()) return@forEach
            val rect = region.box.toPixels(width.toDouble(), height.toDouble())
            if (rect.width < 2.0 || rect.height < 2.0) return@forEach
            RegionBox(region = region, rect = rect, onEdit = onEdit)
        }
    }
}

@Composable
private fun RegionBox(region: Region, rect: PixelRect, onEdit: (Region) -> Unit) {
    val density = LocalDensity.current
    var showSource by remember(region.id, region.version, region.translation) { mutableStateOf(false) }
    val palette = remember(region.textColor, region.backgroundColor, region.status) {
        paletteFor(region)
    }
    val text = if (showSource) region.source else region.translation
    val fontPx = if (region.isVertical) {
        (rect.height * 0.55).coerceIn(9.0, 26.0)
    } else {
        (rect.height * 0.32).coerceIn(9.0, 26.0)
    }
    val fontSize = with(density) { fontPx.toFloat().toSp() }
    val shape = RoundedCornerShape(3.dp)

    Box(
        modifier = Modifier
            .offset(
                x = with(density) { rect.left.toFloat().toDp() },
                y = with(density) { rect.top.toFloat().toDp() },
            )
            .size(
                width = with(density) { rect.width.toFloat().toDp() },
                height = with(density) { rect.height.toFloat().toDp() },
            )
            .graphicsLayer { rotationZ = rect.angle.toFloat() }
            .clip(shape)
            .background(palette.background)
            .border(1.dp, palette.border, shape)
            .pointerInput(region.id, region.version) {
                detectTapGestures(
                    onTap = { showSource = !showSource },
                    onLongPress = { onEdit(region) },
                )
            }
            .padding(2.dp),
        contentAlignment = contentAlignmentOf(region.alignment),
    ) {
        if (region.isVertical) {
            Column(
                modifier = Modifier.fillMaxHeight(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                text.forEach { character ->
                    Text(
                        text = character.toString(),
                        color = palette.text,
                        fontSize = fontSize,
                        lineHeight = fontSize,
                        softWrap = false,
                    )
                }
            }
        } else {
            Text(
                text = text,
                color = palette.text,
                fontSize = fontSize,
                lineHeight = fontSize,
                textAlign = textAlignOf(region.alignment),
                softWrap = true,
            )
        }
    }
}

private data class BubblePalette(val background: Color, val text: Color, val border: Color)

private val DefaultBackground = Color(0xE6111418)
private val DefaultText = Color(0xFFF6F6F6)

/**
 * Detected colours are only used when the pair is legible (WCAG AA), exactly like the browser
 * overlay; otherwise a dark plate with light text is painted so the translation stays readable.
 */
private fun paletteFor(region: Region): BubblePalette {
    val border = when (region.status) {
        SegmentStatus.CONFIRMED -> Color(0xFF4CAF50)
        SegmentStatus.REFINED -> Color(0xFFF2B33D)
        SegmentStatus.DRAFT -> Color(0x80FFFFFF)
    }
    if (!Palette.isLegible(region.backgroundColor, region.textColor)) {
        return BubblePalette(DefaultBackground, DefaultText, border)
    }
    val background = region.backgroundColor?.toColour() ?: DefaultBackground
    val text = region.textColor?.toColour() ?: DefaultText
    return BubblePalette(background, text, border)
}

private fun String.toColour(): Color? = Palette.parseHex(this)?.let { rgb ->
    Color(red = rgb[0], green = rgb[1], blue = rgb[2])
}

private fun contentAlignmentOf(alignment: BubbleAlignment): Alignment = when (alignment) {
    BubbleAlignment.LEFT -> Alignment.CenterStart
    BubbleAlignment.CENTER -> Alignment.Center
    BubbleAlignment.RIGHT -> Alignment.CenterEnd
}

private fun textAlignOf(alignment: BubbleAlignment): TextAlign = when (alignment) {
    BubbleAlignment.LEFT -> TextAlign.Start
    BubbleAlignment.CENTER -> TextAlign.Center
    BubbleAlignment.RIGHT -> TextAlign.End
}
