from __future__ import annotations

from typing import Any

from chrome_lens_py import LensAPI, LensException

from panellingo.core.config import get_settings
from panellingo.core.exceptions import EngineError
from panellingo.modules.translation.domain.entities import (
    HORIZONTAL,
    VERTICAL,
    Box,
    EngineOutput,
    EngineRegion,
)

_ALIGNMENTS = (("RIGHT", "right"), ("CENTER", "center"), ("JUSTIF", "justify"), ("LEFT", "left"))
_GEOMETRY_EPSILON = 1e-4


def _normalise_direction(value: str | None) -> str:
    if value and "TOP_TO_BOTTOM" in value:
        return VERTICAL
    return HORIZONTAL


def _normalise_alignment(value: str | None) -> str:
    if not value:
        return "left"
    for needle, alignment in _ALIGNMENTS:
        if needle in value:
            return alignment
    return "left"


def _argb_to_hex(value: int | None) -> str | None:
    if not value:
        return None
    alpha = (value >> 24) & 0xFF
    if alpha == 0:
        return None
    return f"#{(value & 0xFFFFFF):06x}"


def _line_box(geometry: dict[str, Any], scale: tuple[float, float]) -> Box:
    sx, sy = scale
    return Box.from_center(
        cx=float(geometry["center_x"]) * sx,
        cy=float(geometry["center_y"]) * sy,
        w=float(geometry["width"]) * sx,
        h=float(geometry["height"]) * sy,
        angle=float(geometry.get("angle_deg") or 0.0),
    ).clamped()


def _needs_scale(
    paragraphs: list[dict[str, Any]], image_size: tuple[int, int] = (0, 0)
) -> tuple[float, float]:
    """Lens has been observed sending normalised boxes only; guard against pixel ones."""
    widest = 0.0
    tallest = 0.0
    for paragraph in paragraphs:
        geometry = paragraph.get("geometry") or {}
        widest = max(
            widest, float(geometry.get("center_x", 0.0)) + float(geometry.get("width", 0.0)) / 2
        )
        tallest = max(
            tallest, float(geometry.get("center_y", 0.0)) + float(geometry.get("height", 0.0)) / 2
        )
    if widest <= 1.05 and tallest <= 1.05:
        return (1.0, 1.0)
    width, height = image_size
    if width and height and widest <= width * 1.05 and tallest <= height * 1.05:
        return (1.0 / width, 1.0 / height)
    return (1.0 / widest if widest else 1.0, 1.0 / tallest if tallest else 1.0)


def _match_paragraph(
    line_geometry: dict[str, Any], paragraphs: list[dict[str, Any]], index: int
) -> dict[str, Any] | None:
    cx = float(line_geometry.get("center_x", -1))
    cy = float(line_geometry.get("center_y", -1))
    for paragraph in paragraphs:
        for line in paragraph.get("lines") or []:
            geometry = line.get("geometry") or {}
            if (
                abs(float(geometry.get("center_x", -99)) - cx) < _GEOMETRY_EPSILON
                and abs(float(geometry.get("center_y", -99)) - cy) < _GEOMETRY_EPSILON
            ):
                return paragraph
    if 0 <= index < len(paragraphs):
        return paragraphs[index]
    return None


def build_regions(result: dict[str, Any]) -> EngineOutput:
    """Turn a raw ``process_image`` result into normalised text regions."""
    paragraphs: list[dict[str, Any]] = result.get("detailed_blocks") or []
    blocks: list[dict[str, Any]] = result.get("translation_render_data") or []
    raw_size = result.get("image_size") or [0, 0]
    scale = _needs_scale(paragraphs, (int(raw_size[0]), int(raw_size[1])))
    regions: list[EngineRegion] = []

    for index, block in enumerate(blocks):
        translated = (block.get("translation") or "").strip()
        lines = block.get("lines") or []
        if not lines:
            continue
        box: Box | None = None
        line_boxes: list[Box] = []
        for line in lines:
            geometry = line.get("geometry")
            if not geometry:
                continue
            line_box = _line_box(geometry, scale)
            line_boxes.append(line_box)
            box = line_box if box is None else box.union(line_box)
        if box is None:
            continue
        first_geometry = lines[0]["geometry"]
        paragraph = _match_paragraph(first_geometry, paragraphs, index)
        source = (paragraph or {}).get("text", "").strip()
        text_color = next(
            (line.get("text_color_argb") for line in lines if line.get("text_color_argb")), None
        )
        background = next(
            (
                line.get("background_color_argb")
                for line in lines
                if line.get("background_color_argb")
            ),
            None,
        )
        regions.append(
            EngineRegion(
                source=source,
                translation=translated,
                box=box,
                writing_direction=_normalise_direction(block.get("writing_direction")),
                alignment=_normalise_alignment(block.get("alignment")),
                text_color=_argb_to_hex(text_color),
                background_color=_argb_to_hex(background),
                line_boxes=tuple(line_boxes),
            )
        )

    if not regions and paragraphs:
        # No per-block translation (unsupported target, or OCR-only reply): keep the
        # geometry so the client can still outline what was read.
        whole_text = result.get("translated_text") or ""
        whole: Box | None = None
        paragraph_boxes: list[Box] = []
        for paragraph in paragraphs:
            geometry = paragraph.get("geometry")
            if not geometry:
                continue
            paragraph_box = _line_box(geometry, scale)
            paragraph_boxes.append(paragraph_box)
            whole = paragraph_box if whole is None else whole.union(paragraph_box)
        if whole is not None:
            regions.append(
                EngineRegion(
                    source="\n".join((p.get("text") or "").strip() for p in paragraphs).strip(),
                    translation=whole_text.strip(),
                    box=whole,
                    line_boxes=tuple(paragraph_boxes),
                )
            )

    return EngineOutput(regions=tuple(regions), image_size=(int(raw_size[0]), int(raw_size[1])))


class LensOCR:
    """Google Lens adapter: OCR plus translation in one round trip."""

    name = "lens"

    def __init__(self, api: LensAPI | None = None) -> None:
        self._api = api or LensAPI()

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        settings = get_settings()
        try:
            result = await self._api.process_image(
                image_bytes,
                ocr_language=settings.ocr_language or None,
                target_translation_language=settings.target_language,
                output_format="detailed",
            )
        except LensException as exc:
            raise EngineError(str(exc)) from exc
        except Exception as exc:  # network, decode, protobuf
            raise EngineError(f"lens request failed: {exc}") from exc
        output = build_regions(result)
        # The engine's own render data is used as-is: each block's geometry
        # and per-line colours are what Google Lens's renderer paints, so the
        # overlay repeats them verbatim instead of re-deriving shapes.
        return output
