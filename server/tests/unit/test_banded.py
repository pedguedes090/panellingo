"""Tests for the banding engine that keeps tall scans off the downscale path."""

import asyncio
import io

import pytest
from PIL import Image, ImageDraw

from panellingo.infrastructure.ocr.banded import BandedEngine, _needs_banding
from panellingo.modules.translation.domain.entities import Box, EngineOutput, EngineRegion

BAND_BLUE = (88, 95, 145)
INK = (20, 20, 24)
PAPER = (255, 255, 255)


def _tall_page() -> bytes:
    """970x3400: three caption bands, one of them straddling the naive cut."""
    image = Image.new("RGB", (970, 3400), PAPER)
    draw = ImageDraw.Draw(image)
    for top in (300, 1450, 2700):  # 1450..1560 straddles a 1500 px cut
        draw.rectangle((0, top, 969, top + 110), fill=BAND_BLUE)
        draw.rectangle((100, top + 30, 870, top + 80), fill=INK)
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


def _small_page() -> bytes:
    image = Image.new("RGB", (300, 200), PAPER)
    buffer = io.BytesIO()
    image.save(buffer, "PNG")
    return buffer.getvalue()


class RecordingEngine:
    """Stands in for the OCR adapter: reports each band's size, finds the ink."""

    name = "lens"

    def __init__(self) -> None:
        self.sizes: list[tuple[int, int]] = []

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        image = Image.open(io.BytesIO(image_bytes)).convert("RGB")
        self.sizes.append(image.size)
        width, height = image.size
        regions = []
        rows = sorted({y for y in range(height) if image.getpixel((width // 2, y)) == INK})
        if rows:
            start = rows[0]
            previous = rows[0]
            for y in rows[1:] + [rows[-1] + 10]:
                if y > previous + 1:
                    top, bottom = start, previous
                    box = Box(
                        x=100 / width,
                        y=top / height,
                        w=770 / width,
                        h=(bottom - top + 1) / height,
                    )
                    regions.append(
                        EngineRegion(
                            source="x",
                            translation="dịch",
                            box=box,
                            line_boxes=(box,),
                        )
                    )
                    start = y
                previous = y
        return EngineOutput(regions=tuple(regions), image_size=(width, height))


def await_call(engine, payload):
    return asyncio.run(engine.translate(payload))


def test_small_images_take_the_direct_path() -> None:
    inner = RecordingEngine()
    engine = BandedEngine(inner)
    output = await_call(engine, _small_page())
    assert inner.sizes == [(300, 200)]
    assert len(output.regions) == 0


def test_needs_banding_mirrors_the_endpoint_budget() -> None:
    assert not _needs_banding(970, 919)  # a normal page
    assert not _needs_banding(1200, 1200)  # area over, both edges inside
    assert _needs_banding(970, 3400)  # tall chapter image
    assert _needs_banding(2000, 2000)


def test_tall_scans_are_cut_at_quiet_rows_and_remapped() -> None:
    inner = RecordingEngine()
    engine = BandedEngine(inner)
    output = await_call(engine, _tall_page())

    # every band stayed inside the endpoint's budget - no downscale
    assert all(width <= 1600 and height <= 1600 for width, height in inner.sizes)
    assert len(inner.sizes) >= 3

    # the straddling text block (rows 1450..1560) came back exactly once, in
    # full-image coordinates, with its per-line boxes remapped too
    straddlers = [
        region
        for region in output.regions
        if 0.40 <= region.box.y and region.box.y + region.box.h <= 0.48
    ]
    assert len(straddlers) == 1
    region = straddlers[0]
    # the ink line inside the straddling band sits at rows 1480..1530
    assert region.box.y * 3400 == pytest.approx(1480, abs=2)
    assert region.box.h * 3400 == pytest.approx(51, abs=4)
    assert region.line_boxes[0].y * 3400 == pytest.approx(1480, abs=2)

    # regions tile the whole page: first near the top, last near the bottom
    tops = sorted(round(r.box.y * 3400) for r in output.regions)
    assert tops[0] < 400 and tops[-1] > 2600
