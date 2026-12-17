"""Slice oversized scans into Lens-budget bands before OCR.

The Lens endpoint downsizes anything beyond 1600 px on a side (1.5 MP): a
chapter served as one tall image arrives at a fifth of its size and the
small dialogue text dies in the resize. ``BandedEngine`` wraps any OCR
engine: inputs the endpoint would shrink are cut into bands of at most
1350 px at the quietest row around each cut - a gutter, never a bubble -
each band carries 120 px of its neighbour as context, and every region
(with its per-line boxes) is remapped back to the full image's coordinates.
A region detected in a band's overlap zone belongs to whichever band's core
holds its centre, so nothing is translated twice.
"""

from __future__ import annotations

import io
import logging
from typing import Any

from panellingo.modules.translation.domain.entities import Box, EngineOutput, EngineRegion

logger = logging.getLogger(__name__)

_MAX_EDGE = 1600  # the endpoint's budget on every side
_MAX_AREA = 1_500_000
_BAND_PX = 1350  # 1350 + 2*120 of context stays inside the 1600 budget
_CUT_WINDOW = 160
_OVERLAP_PX = 120


def _needs_banding(width: int, height: int) -> bool:
    """Exactly the condition under which the endpoint would downscale."""
    return width * height > _MAX_AREA and (width > _MAX_EDGE or height > _MAX_EDGE)


def _quiet_row(gray, centre: int, half_window: int) -> int:
    """The row whose brightness hews closest to flat near ``centre``.

    Eight samples per row (one resize) score the spread; a gutter - white,
    black, anything uniform - wins over any row with ink in it.
    """
    width, height = gray.size
    from_edge = max(1, int(centre - half_window))
    to_edge = min(height - 2, int(centre + half_window))
    if to_edge <= from_edge:
        return int(centre)
    strip = gray.crop((0, from_edge, width, to_edge + 1)).resize((8, to_edge + 1 - from_edge))
    pixels = list(strip.tobytes())  # "L" mode: one brightness byte per sample
    best_row = (from_edge + to_edge) // 2
    best_spread = float("inf")
    for row in range(to_edge + 1 - from_edge):
        samples = pixels[row * 8 : (row + 1) * 8]
        spread = max(samples) - min(samples)
        if spread < best_spread:
            best_spread = spread
            best_row = from_edge + row
            if spread == 0:
                break
    return best_row


def _plan_bands(gray, height: int) -> tuple[list[int], list[tuple[int, int]]]:
    """Cut positions at quiet rows, and the overlap-padded pixel ranges."""
    cuts = [0]
    target = _BAND_PX
    while target < height - 40:
        if height - target < 160:
            break  # the tail rides along with the last band
        cut = _quiet_row(gray, target, _CUT_WINDOW)
        cut = max(cut, cuts[-1] + 200)
        cut = min(cut, height - 160)
        if cut <= cuts[-1]:
            break
        cuts.append(cut)
        target = cut + _BAND_PX
    cuts.append(height)

    bands: list[tuple[int, int]] = []
    for index in range(len(cuts) - 1):
        top = max(0, cuts[index] - (_OVERLAP_PX if index > 0 else 0))
        bottom = min(height, cuts[index + 1] + (_OVERLAP_PX if index < len(cuts) - 2 else 0))
        bands.append((top, bottom))
    return cuts, bands


def _remap(region: EngineRegion, top: int, bottom: int, full_height: int) -> EngineRegion:
    """A band's normalised geometry lifted back to the full image's."""
    band_height = bottom - top

    def lift(box: Box) -> Box:
        return Box(
            x=box.x,
            y=(top + box.y * band_height) / full_height,
            w=box.w,
            h=box.h * band_height / full_height,
            angle=box.angle,
        )

    return EngineRegion(
        source=region.source,
        translation=region.translation,
        box=lift(region.box),
        writing_direction=region.writing_direction,
        alignment=region.alignment,
        text_color=region.text_color,
        background_color=region.background_color,
        line_boxes=tuple(lift(line) for line in region.line_boxes),
    )


class BandedEngine:
    """Slice oversized scans into budget bands; delegate each to the inner engine."""

    def __init__(self, inner: Any) -> None:
        self._inner = inner

    @property
    def name(self) -> str:
        return self._inner.name

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        from PIL import Image

        probe = Image.open(io.BytesIO(image_bytes))
        width, height = probe.size
        if not _needs_banding(width, height):
            return await self._inner.translate(image_bytes)

        gray = probe.convert("L")
        cuts, bands = _plan_bands(gray, height)
        logger.info("banding %dx%d into %d bands", width, height, len(bands))
        regions: list[EngineRegion] = []
        for index, (top, bottom) in enumerate(bands):
            band = probe.crop((0, top, width, bottom))
            buffer = io.BytesIO()
            band.save(buffer, "PNG")
            output = await self._inner.translate(buffer.getvalue())
            core_top, core_bottom = cuts[index], cuts[index + 1]
            for region in output.regions:
                mapped = _remap(region, top, bottom, height)
                centre = (mapped.box.y + mapped.box.h / 2) * height
                if core_top <= centre < core_bottom:
                    regions.append(mapped)
        return EngineOutput(regions=tuple(regions), image_size=(width, height))
