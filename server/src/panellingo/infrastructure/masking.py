"""Expand OCR line boxes to the full band or bubble behind them.

Google Lens translate looks typeset because it paints the whole caption band
or bubble, not just the glyphs. The engine returns tight per-line boxes; this
module grows each box across the background it sits on, using the image
pixels, so the overlay covers the original text completely instead of leaving
it peeking out at the edges.

Real pages rarely have one flat colour behind a line: caption bands are
textured and shade from dark at the glyph line to light at the band edge, so
comparing every row against one fixed colour fails immediately. Growth
therefore chains row to row - each row compares against the previous row's
dominant colour and tolerates a small step - while a global ceiling on the
distance from the seed colour (the surface right next to the text) keeps the
walk on one surface: a textured band yes, the next panel's black outline only
as a thin crossing, the panel beyond it never.

Growth is bounded (bands and bubbles are far taller than a line, but never
infinitely wide) and every failure returns the input untouched: masking is
cosmetic and must never break a translation.
"""

from __future__ import annotations

from io import BytesIO
from typing import Any

from panellingo.modules.translation.domain.entities import Box, EngineRegion

_MAX_GROW_W = 1.6  # never widen past 1.6x the line box
_MAX_GROW_H = 4.0  # a band or bubble is much taller than one line
_TOLERANCE = 48  # per-channel step between adjacent rows that keeps growing
_RECOVERY_TOLERANCE = 64  # after one crossed row, the surface may resume this close
_CEILING = 80  # hard cap: how far any grown row may sit from the seed colour
_CROSS = 1  # thin borders / glyph-bleed rows crossed before recovery is required


def _load(image_bytes: bytes):
    from PIL import Image  # lazy: only masking touches pixels

    image = Image.open(BytesIO(image_bytes)).convert("RGB")
    return image.load(), image.size


def _close(a: tuple[int, int, int], b: tuple[int, int, int], tolerance: int) -> bool:
    return all(abs(x - y) <= tolerance for x, y in zip(a, b, strict=False))


def _mode_colour(
    samples: list[tuple[int, int, int]], bucket: int = 8
) -> tuple[int, int, int] | None:
    """The dominant colour of a sample set, bucketed to absorb texture noise."""
    if not samples:
        return None
    counts: dict[tuple[int, int, int], int] = {}
    for sample in samples:
        key = (
            sample[0] // bucket * bucket,
            sample[1] // bucket * bucket,
            sample[2] // bucket * bucket,
        )
        counts[key] = counts.get(key, 0) + 1
    return max(counts, key=lambda key: counts[key])


def _line_colour(
    px: Any,
    size: tuple[int, int],
    axis: str,
    position: int,
    low: int,
    high: int,
) -> tuple[int, int, int] | None:
    """Dominant colour of one candidate row (axis="y") or column (axis="x")."""
    width, height = size
    if axis == "y":
        if position < 0 or position >= height:
            return None
        low, high = max(0, low), min(width - 1, high)
        if high <= low:
            return None
        step = max(1, (high - low) // 24)
        return _mode_colour([px[x, position] for x in range(low, high + 1, step)])
    if position < 0 or position >= width:
        return None
    low, high = max(0, low), min(height - 1, high)
    if high <= low:
        return None
    step = max(1, (high - low) // 12)
    return _mode_colour([px[position, y] for y in range(low, high + 1, step)])


def _grow(
    px: Any,
    size: tuple[int, int],
    axis: str,
    fixed_low: int,
    fixed_high: int,
    edge: int,
    step: int,
    limit: int,
) -> tuple[int, int]:
    """Walk outward from the box edge while the surface keeps being the same.

    Returns the final position and how far was walked. The seed - the mode of
    the first rows adjacent to the box - anchors the surface (a seed row that
    lands on a glyph stroke is outvoted by its background neighbours); every
    accepted row must stay within ``_CEILING`` of the seed and within
    ``_TOLERANCE`` of the previous row. One thin border or glyph-bleed row may
    be crossed, after which the surface resumes near the colour it had before
    the crossing, still under the seed ceiling.
    """
    seed_samples: list[tuple[int, int, int]] = []
    seed_row = edge
    for offset in range(3):
        colour = _line_colour(px, size, axis, edge + step * offset, fixed_low, fixed_high)
        if colour is None:
            break
        seed_samples.append(colour)
        seed_row = edge + step * offset
    if not seed_samples:
        return edge, 0
    seed = _mode_colour(seed_samples, bucket=16) or seed_samples[0]

    position = seed_row
    reference = seed
    crossed = 0
    grown = len(seed_samples)
    while grown < limit:
        nxt = position + step
        colour = _line_colour(px, size, axis, nxt, fixed_low, fixed_high)
        if colour is None:  # image edge
            break
        if _close(colour, reference, _TOLERANCE) and _close(colour, seed, _CEILING):
            position, reference, crossed = nxt, colour, 0
            grown += 1
        elif crossed < _CROSS:
            # One thin border or bleed row: step over it, keep the reference
            # so the surface has to resume on the next row.
            position, crossed = nxt, crossed + 1
            grown += 1
        elif _close(colour, reference, _RECOVERY_TOLERANCE) and _close(colour, seed, _CEILING):
            position, reference, crossed = nxt, colour, 0
            grown += 1
        else:
            break
    return position, grown


def _expand(px: Any, size: tuple[int, int], box: Box) -> Box:
    width, height = size
    left = round(box.x * width)
    top = round(box.y * height)
    right = round((box.x + box.w) * width) - 1
    bottom = round((box.y + box.h) * height) - 1
    max_up = int(_MAX_GROW_H * (bottom - top + 1))
    max_side = int(_MAX_GROW_W * (right - left + 1))

    top, _ = _grow(px, size, "y", left, right, top - 1, -1, max_up)
    bottom, _ = _grow(px, size, "y", left, right, bottom + 1, 1, max_up)
    left, _ = _grow(px, size, "x", top, bottom, left - 1, -1, max_side)
    right, _ = _grow(px, size, "x", top, bottom, right + 1, 1, max_side)

    return Box(
        x=left / width,
        y=top / height,
        w=(right - left + 1) / width,
        h=(bottom - top + 1) / height,
        angle=box.angle,
    )


def expand_regions(image_bytes: bytes, regions: list[EngineRegion]) -> list[EngineRegion]:
    """Each region's box grown across its background; failures pass through."""
    if not regions or not image_bytes:
        return regions
    try:
        px, size = _load(image_bytes)
        if size[0] < 8 or size[1] < 8:
            return regions
        return [
            EngineRegion(
                source=region.source,
                translation=region.translation,
                box=_expand(px, size, region.box).clamped(),
                writing_direction=region.writing_direction,
                alignment=region.alignment,
                text_color=region.text_color,
                background_color=region.background_color,
            )
            for region in regions
        ]
    except Exception:  # corrupt image, no PIL, anything: keep the engine's boxes
        return regions
