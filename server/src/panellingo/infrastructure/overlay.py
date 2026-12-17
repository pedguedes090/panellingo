"""Composite the translated overlay onto the scan, the way Chromium does.

chrome_lens_py reproduces Google Lens's own overlay renderer: the server's
per-line boxes say exactly what the original text covered, the hull of their
corners is the shape to erase (a rectangle takes in too much, an ellipse too
little), and the translation is wrapped and fitted into that area by a binary
search over the font size. This module drives those primitives directly with
the REFINED text - the LLM post-edit happens before compositing, so the
picture carries the final translation, not the engine's draft.

The client gets one flat PNG it stamps over the page at the anchor's exact
position: a finished translation is a picture, not a widget. Every failure
returns None and the client falls back to its own box renderer.
"""

from __future__ import annotations

import base64
import io
import logging
import math
import re
from collections.abc import Iterable
from typing import Any

from panellingo.modules.translation.domain.entities import Box

logger = logging.getLogger(__name__)

_HULL_PAD_RATIO = 0.15  # grow the erase this far past the thinnest line
_INK = (25, 25, 34, 255)
_PAPER = (255, 255, 255, 255)


def _hex_to_rgba(value: Any, fallback: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    if not isinstance(value, str):
        return fallback
    match = re.fullmatch(r"#?([0-9a-fA-F]{6})", value.strip())
    if not match:
        return fallback
    number = int(match.group(1), 16)
    return ((number >> 16) & 255, (number >> 8) & 255, number & 255, 255)


def _corners(box: Box, width: int, height: int) -> list[tuple[float, float]]:
    """The four corners of a (possibly rotated) line box, in image pixels."""
    cx = (box.x + box.w / 2) * width
    cy = (box.y + box.h / 2) * height
    half_w = box.w * width / 2
    half_h = box.h * height / 2
    angle = -math.radians(box.angle)
    cos_a, sin_a = math.cos(angle), math.sin(angle)
    return [
        (cx + dx * cos_a - dy * sin_a, cy + dx * sin_a + dy * cos_a)
        for dx, dy in ((-half_w, -half_h), (half_w, -half_h), (half_w, half_h), (-half_w, half_h))
    ]


def _hull(points: list[tuple[float, float]]) -> list[tuple[float, float]]:
    """Andrew's monotone chain, as in the reference renderer."""
    if len(points) < 3:
        return list(points)
    ordered = sorted(set(points))

    def half(sequence):
        chain: list[tuple[float, float]] = []
        for point in sequence:
            while len(chain) >= 2:
                (ox, oy), (ax, ay) = chain[-2], chain[-1]
                if (ax - ox) * (point[1] - oy) - (ay - oy) * (point[0] - ox) > 0:
                    break
                chain.pop()
            chain.append(point)
        return chain[:-1]

    return half(ordered) + half(reversed(ordered))


def _composite(dest, src, x: float, y: float) -> None:
    """alpha_composite that tolerates the tile hanging off the image edge."""
    x, y = int(x), int(y)
    left, top = max(0, -x), max(0, -y)
    right = min(src.width, dest.width - x)
    bottom = min(src.height, dest.height - y)
    if right <= left or bottom <= top:
        return
    if (left, top, right, bottom) != (0, 0, src.width, src.height):
        src = src.crop((left, top, right, bottom))
    dest.alpha_composite(src, (x + left, y + top))


def _erase(
    canvas,
    shape: list[tuple[float, float]],
    colour: tuple[int, int, int, int],
    pad: int,
) -> None:
    """Paint one solid rounded hull over everything the source text covered."""
    from PIL import Image, ImageDraw

    if len(shape) < 3:
        return
    margin = pad + 2
    x0 = max(0, math.floor(min(x for x, _ in shape)) - margin)
    y0 = max(0, math.floor(min(y for _, y in shape)) - margin)
    x1 = math.ceil(max(x for x, _ in shape)) + margin
    y1 = math.ceil(max(y for _, y in shape)) + margin
    local = [(x - x0, y - y0) for x, y in shape]
    layer = Image.new("RGBA", (x1 - x0, y1 - y0), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    draw.polygon(local, fill=colour)
    if pad > 0:
        draw.line(local + [local[0]], fill=colour, width=pad * 2, joint="curve")
        for x, y in local:
            draw.ellipse((x - pad, y - pad, x + pad, y + pad), fill=colour)
    _composite(canvas, layer, x0, y0)


def _draw_text(
    canvas,
    lines: list[str],
    plan,
    size: int,
    origin: tuple[float, float],
    extent: tuple[float, float],
    fill: tuple[int, int, int, int],
    outline_colour: tuple[int, int, int, int],
    align: str,
    angle: float = 0.0,
) -> None:
    """Pre-wrapped lines centred in a pixel rect, tilted with its box."""
    from PIL import Image, ImageDraw

    sized = plan.at(size)
    ascent, descent = sized.getmetrics()
    em = ascent + descent
    outline = max(1, round(size * 0.02))
    tile_w, tile_h = max(1, round(extent[0])), max(1, round(extent[1]))
    tile = Image.new("RGBA", (tile_w, tile_h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(tile)
    y = (extent[1] - len(lines) * em) / 2
    for line in lines:
        advance = sized.getlength(line)
        offsets = {"left": 0.0, "right": tile_w - advance}.get(align, (tile_w - advance) / 2)
        sized.draw(
            draw,
            (offsets, y),
            line,
            fill=fill,
            stroke_width=outline,
            stroke_fill=outline_colour,
        )
        y += em
    if abs(angle) > 0.05:
        # Rotated boxes carry their tilt in the angle: spin the tile to
        # match and set it back centred on the rect it belongs to.
        tile = tile.rotate(angle, expand=True, resample=Image.Resampling.BICUBIC)
        _composite(
            canvas,
            tile,
            origin[0] + extent[0] / 2 - tile.width / 2,
            origin[1] + extent[1] / 2 - tile.height / 2,
        )
        return
    _composite(canvas, tile, origin[0], origin[1])


def _field(region: Any, name: str) -> Any:
    """Regions arrive as dicts (service drafts) or dataclasses (stored)."""
    if isinstance(region, dict):
        return region.get(name)
    return getattr(region, name, None)


def _as_box(value: Any) -> Box:
    if isinstance(value, Box):
        return value
    if isinstance(value, dict):
        return Box.from_dict(value)
    raise TypeError(f"not a box: {value!r}")


def render_overlay(image_bytes: bytes, regions: Iterable[Any]) -> str | None:
    """Composite the refined translations onto the scan; None on any failure.

    Each region needs: ``box``, ``line_boxes`` (optional per-line geometry),
    ``translation``, ``text_color``, ``background_color``,
    ``writing_direction`` and ``alignment``.
    """
    if not image_bytes:
        return None
    try:
        from chrome_lens_py.core.render_fonts import FontPlan
        from chrome_lens_py.core.text_renderer import fit_text_block
        from chrome_lens_py.utils.font_manager import get_default_system_font_path
        from PIL import Image

        blocks = [region for region in regions if str(_field(region, "translation") or "").strip()]
        if not blocks:
            return None
        image = Image.open(io.BytesIO(image_bytes)).convert("RGBA")
        width, height = image.size
        if width < 8 or height < 8:
            return None
        preferred = get_default_system_font_path()

        for region in blocks:
            text = str(_field(region, "translation")).strip()
            line_boxes = tuple(_as_box(entry) for entry in (_field(region, "line_boxes") or ()))
            box: Box = _as_box(_field(region, "box"))
            shape_boxes = line_boxes or (box,)
            background = _hex_to_rgba(_field(region, "background_color"), _PAPER)
            fill = _hex_to_rgba(_field(region, "text_color"), _INK)

            points: list[tuple[float, float]] = []
            for line_box in shape_boxes:
                points.extend(_corners(line_box, width, height))
            thinnest = min(min(line_box.w * width, line_box.h * height) for line_box in shape_boxes)
            _erase(image, _hull(points), background, int(round(thinnest * _HULL_PAD_RATIO)))

            angle = 0.0
            if (_field(region, "writing_direction") or "horizontal") == "vertical":
                # A Latin line flows down its column: fit along the column's
                # length, spin it to the column's tilt and set it back inside
                # the column it came from - never a slab across the artwork.
                cx, cy = (box.x + box.w / 2) * width, (box.y + box.h / 2) * height
                budget_w = box.h * height
                budget_h = min(box.w * width * 1.15, height)
                angle = -(90.0 + (box.angle or 0.0))
                origin = (cx - budget_w / 2, cy - budget_h / 2)
            else:
                angle = -(box.angle or 0.0)
                origin = (box.x * width, box.y * height)
                budget_w = box.w * width
                budget_h = box.h * height
            if budget_w < 4 or budget_h < 4:
                continue
            plan = FontPlan.resolve(text, preferred)
            _, size, lines = fit_text_block(text, plan, budget_w, budget_h)
            align = _field(region, "alignment") or "center"
            _draw_text(
                image,
                lines,
                plan,
                size,
                origin,
                (budget_w, budget_h),
                fill,
                background,
                align,
                angle,
            )

        buffer = io.BytesIO()
        image.save(buffer, format="PNG")
        return base64.b64encode(buffer.getvalue()).decode("ascii")
    except Exception:  # no PIL, no font, corrupt image: the client keeps its boxes
        logger.exception("overlay compositing failed")
        return None
