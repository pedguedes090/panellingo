"""Tests for the server-side overlay compositing (the Chromium-style picture)."""

import base64
import io

from PIL import Image, ImageDraw

from panellingo.infrastructure.overlay import render_overlay
from panellingo.modules.translation.domain.entities import Box

PAPER = (255, 255, 255)
INK = (20, 20, 24)
BAND = (88, 95, 145)


def _page_with_line() -> bytes:
    image = Image.new("RGB", (300, 200), PAPER)
    draw = ImageDraw.Draw(image)
    draw.rectangle((60, 72, 240, 88), fill=INK)  # the text line
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


def _region(**overrides):
    region = {
        "source": "text",
        "translation": "bản dịch",
        "box": Box(x=60 / 300, y=72 / 200, w=180 / 300, h=16 / 200),
        "line_boxes": (Box(x=60 / 300, y=72 / 200, w=180 / 300, h=16 / 200),),
        "writing_direction": "horizontal",
        "alignment": "center",
        "text_color": "#ebf3ff",
        "background_color": "#585f91",
    }
    region.update(overrides)
    return region


def _decode(overlay: str) -> Image.Image:
    return Image.open(io.BytesIO(base64.b64decode(overlay))).convert("RGB")


def test_the_hull_erases_the_source_line() -> None:
    overlay = render_overlay(_page_with_line(), [_region()])
    assert overlay is not None

    painted = _decode(overlay)
    # where the black glyphs used to be, the block's background now sits
    assert painted.getpixel((150, 80)) == BAND


def test_a_vertical_block_is_set_inside_its_column() -> None:
    # a tall narrow column with a Latin translation: the text is rotated to
    # flow down the column instead of sprawling across the artwork
    column = Box(x=0.9, y=0.1, w=0.03, h=0.5)
    overlay = render_overlay(
        _page_with_line(),
        [
            _region(
                translation="Tencent Animation",
                box=column,
                line_boxes=(column,),
                writing_direction="vertical",
                background_color="#ffebd7",
                text_color="#c0420f",
            )
        ],
    )
    assert overlay is not None
    painted = _decode(overlay)
    colours = {painted.getpixel((x, y)) for x in range(260, 300, 2) for y in range(40, 160, 8)}
    assert any(colour != PAPER for colour in colours)


def test_garbage_bytes_return_none() -> None:
    assert render_overlay(b"not an image", [_region()]) is None


def test_nothing_to_draw_returns_none() -> None:
    assert render_overlay(_page_with_line(), []) is None
    assert render_overlay(_page_with_line(), [_region(translation="  ")]) is None
