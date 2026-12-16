"""Tests for the pixel masking that makes the overlay cover the whole band."""

import io
import random

import pytest
from PIL import Image, ImageDraw

from panellingo.infrastructure.masking import expand_regions
from panellingo.modules.translation.domain.entities import Box, EngineRegion

BAND_BLUE = (88, 95, 145)
PAPER = (255, 255, 255)
INK = (20, 20, 24)


def _page_with_band() -> bytes:
    """A caption band across the page with a tight line of text inside it."""
    image = Image.new("RGB", (300, 200), PAPER)
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 60, 299, 100), fill=BAND_BLUE)  # the band
    draw.rectangle((60, 72, 240, 88), fill=INK)  # the text line inside it
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


def _page_with_gradient_band() -> bytes:
    """A textured caption band: it shades from dark at the glyphs to light."""
    image = Image.new("RGB", (300, 200), PAPER)
    draw = ImageDraw.Draw(image)
    for offset in range(41):  # rows 60..100, one colour step per row
        shade = (60 + offset, 70 + offset, 120 + offset)
        draw.line((0, 60 + offset, 299, 60 + offset), fill=shade)
    draw.rectangle((60, 72, 240, 88), fill=INK)
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


def _page_of_busy_art() -> bytes:
    """Per-pixel noise: no surface to grow across anywhere."""
    rng = random.Random(7)
    image = Image.new("RGB", (300, 200))
    image.putdata(
        [(rng.randrange(256), rng.randrange(256), rng.randrange(256)) for _ in range(300 * 200)]
    )
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


def _region(box: Box) -> EngineRegion:
    return EngineRegion(source="text", translation="bản dịch", box=box)


def test_a_line_box_grows_across_the_whole_band() -> None:
    # Tight box around the text line: y 72..88 of 200 -> (0.36, 0.08 tall)
    tight = Box(x=60 / 300, y=72 / 200, w=180 / 300, h=16 / 200)
    expanded = expand_regions(_page_with_band(), [_region(tight)])[0].box

    assert expanded.y == pytest.approx(60 / 200, abs=0.012)  # band top; up to 2 px of bleed
    assert expanded.h == pytest.approx(40 / 200, abs=0.03)  # covers the whole band
    assert expanded.w >= tight.w  # and spreads across the band, never narrower


def test_a_line_box_grows_across_a_gradient_band() -> None:
    # The band shades row by row; a fixed reference colour would stall, the
    # chained walk must still reach the band's top and bottom.
    tight = Box(x=60 / 300, y=72 / 200, w=180 / 300, h=16 / 200)
    expanded = expand_regions(_page_with_gradient_band(), [_region(tight)])[0].box

    assert expanded.y == pytest.approx(60 / 200, abs=0.012)
    assert expanded.h == pytest.approx(41 / 200, abs=0.03)


def test_busy_art_does_not_grow_the_box() -> None:
    # On noise there is no surface: the box may bleed a couple of pixels but
    # must never balloon into the surrounding art.
    tight = Box(x=0.4, y=0.45, w=0.2, h=0.08)
    expanded = expand_regions(_page_of_busy_art(), [_region(tight)])[0].box

    assert expanded.w <= tight.w + 12 / 300
    assert expanded.h <= tight.h + 12 / 200


def test_a_box_on_plain_paper_stays_put() -> None:
    # A line floating on uniform paper has nothing to grow into that matters:
    # growth stops at the max bound, and never leaves the image.
    tight = Box(x=0.2, y=0.45, w=0.4, h=0.08)
    expanded = expand_regions(_page_with_band(), [_region(tight)])[0].box

    assert expanded.x >= 0 and expanded.y >= 0
    assert expanded.x + expanded.w <= 1.0 and expanded.y + expanded.h <= 1.0
    assert expanded.y <= tight.y and expanded.h >= tight.h


def test_garbage_bytes_return_the_original_boxes() -> None:
    tight = Box(x=0.1, y=0.1, w=0.2, h=0.1)
    regions = [_region(tight)]
    assert expand_regions(b"not an image", regions) == regions


def test_empty_input_is_a_pass_through() -> None:
    assert expand_regions(_page_with_band(), []) == []
