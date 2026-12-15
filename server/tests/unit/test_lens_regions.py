from panellingo.infrastructure.ocr.lens import build_regions
from panellingo.modules.translation.domain.entities import HORIZONTAL, VERTICAL


def _paragraph(text: str, cx: float, cy: float, w: float, h: float, angle: float = 0.0) -> dict:
    geometry = {"center_x": cx, "center_y": cy, "width": w, "height": h, "angle_deg": angle}
    return {
        "text": text,
        "geometry": geometry,
        "lines": [{"text": text, "geometry": geometry, "words": []}],
    }


def _block(cx: float, cy: float, w: float, h: float, translation: str, **kwargs) -> dict:
    return {
        "translation": translation,
        "writing_direction": kwargs.get("direction", "DEFAULT_WRITING_DIRECTION_LEFT_TO_RIGHT"),
        "alignment": kwargs.get("alignment", "DEFAULT_LEFT_ALIGNED"),
        "justified": False,
        "lines": [
            {
                "geometry": {
                    "center_x": cx,
                    "center_y": cy,
                    "width": w,
                    "height": h,
                    "angle_deg": 0.0,
                },
                "text_color_argb": kwargs.get("text_color", 4281150765),
                "background_color_argb": kwargs.get("background", 4294967295),
            }
        ],
    }


def test_builds_one_region_per_translated_block() -> None:
    result = {
        "detailed_blocks": [_paragraph("おはよう", 0.25, 0.5, 0.2, 0.1)],
        "translation_render_data": [_block(0.25, 0.5, 0.2, 0.1, "Chào buổi sáng")],
        "image_size": [400, 120],
    }
    output = build_regions(result)
    assert len(output.regions) == 1
    region = output.regions[0]
    assert region.source == "おはよう"
    assert region.translation == "Chào buổi sáng"
    assert region.box.x == 0.15 and region.box.y == 0.45
    assert region.box.w == 0.2 and region.box.h == 0.1
    assert region.writing_direction == HORIZONTAL
    assert region.alignment == "left"
    assert region.text_color is not None and region.text_color.startswith("#")
    assert region.background_color == "#ffffff"
    assert output.source_text == "おはよう"
    assert output.translation_text == "Chào buổi sáng"


def test_maps_vertical_text_and_alignment() -> None:
    result = {
        "detailed_blocks": [_paragraph("ドン", 0.5, 0.5, 0.1, 0.4)],
        "translation_render_data": [
            _block(
                0.5,
                0.5,
                0.1,
                0.4,
                "ĐÙNG",
                direction="DEFAULT_WRITING_DIRECTION_TOP_TO_BOTTOM",
                alignment="DEFAULT_RIGHT_ALIGNED",
            )
        ],
        "image_size": [100, 100],
    }
    region = build_regions(result).regions[0]
    assert region.writing_direction == VERTICAL
    assert region.alignment == "right"


def test_unions_multi_line_block() -> None:
    block = _block(0.5, 0.2, 0.4, 0.1, "hai dòng")
    block["lines"].append(
        {
            "geometry": {
                "center_x": 0.5,
                "center_y": 0.35,
                "width": 0.4,
                "height": 0.1,
                "angle_deg": 0.0,
            }
        }
    )
    result = {
        "detailed_blocks": [_paragraph("ふたつ", 0.5, 0.2, 0.4, 0.1)],
        "translation_render_data": [block],
        "image_size": [200, 200],
    }
    region = build_regions(result).regions[0]
    assert round(region.box.y, 4) == 0.15
    assert round(region.box.h, 4) == 0.25


def test_falls_back_to_whole_translation_without_blocks() -> None:
    result = {
        "detailed_blocks": [_paragraph("HELLO", 0.25, 0.5, 0.2, 0.1)],
        "translation_render_data": [],
        "translated_text": "XIN CHÀO",
        "image_size": [400, 120],
    }
    regions = build_regions(result).regions
    assert len(regions) == 1
    assert regions[0].translation == "XIN CHÀO"
    assert regions[0].source == "HELLO"


def test_rescales_pixel_coordinates() -> None:
    result = {
        "detailed_blocks": [_paragraph("A", 400.0, 100.0, 80.0, 20.0)],
        "translation_render_data": [_block(400.0, 100.0, 80.0, 20.0, "B")],
        "image_size": [800, 200],
    }
    region = build_regions(result).regions[0]
    assert region.box.x < 1 and region.box.w < 1
    assert round(region.box.w, 2) == 0.1


def test_empty_result() -> None:
    output = build_regions(
        {"detailed_blocks": [], "translation_render_data": [], "image_size": [0, 0]}
    )
    assert output.regions == ()
    assert output.source_text == "" and output.translation_text == ""
