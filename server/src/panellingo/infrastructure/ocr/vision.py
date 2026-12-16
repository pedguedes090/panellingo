"""Second OcrEngine: any OpenAI-compatible vision model, no vendor SDK.

Lens does OCR and translation in one proprietary round trip. This adapter trades
that for portability: one image plus a strict-JSON instruction goes to whatever
``llm_base_url`` points at, so moving provider is a config change, not a rewrite.
It is also the fallback when Lens refuses a page (hard watermarking, odd scripts).
"""

from __future__ import annotations

import base64
import json
import re
from typing import Any

import httpx

from panellingo.core.config import Settings, get_settings
from panellingo.core.exceptions import EngineError
from panellingo.infrastructure.masking import expand_regions
from panellingo.modules.translation.domain.entities import (
    HORIZONTAL,
    VERTICAL,
    Box,
    EngineOutput,
    EngineRegion,
)

REGION_PROMPT = (
    "Bạn là OCR + dịch cho truyện tranh (manga/manhwa/manhua). Nhận một ảnh, "
    "trả về các khung thoại đã dịch.\n"
    "Quy tắc:\n"
    "- Toạ độ tính theo tỉ lệ 0..1 của ảnh (gốc trên-trái, y hướng xuống).\n"
    "- angle là độ nghiêng của dòng chữ theo chiều kim đồng hồ, 0 nếu thẳng.\n"
    "- dir là 'v' nếu chữ dọc (tiếng Nhật/Trung xếp dọc), 'h' nếu ngang.\n"
    "- Giữ nguyên thứ tự đọc; không thêm lời dẫn, không giải thích.\n"
    'Định dạng: {"regions": [{"s": "nguyên văn", "t": "bản dịch", '
    '"box": {"x": 0.1, "y": 0.2, "w": 0.4, "h": 0.1, "angle": 0}, "dir": "h"}]}'
)

_JSON_OBJECT = re.compile(r"\{.*\}", re.DOTALL)


def image_size(data: bytes) -> tuple[int, int]:
    """Width/height from a PNG or JPEG header. (0, 0) when the format is unknown."""
    if len(data) > 24 and data[:8] == b"\x89PNG\r\n\x1a\n":
        return int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
    if data[:2] == b"\xff\xd8":
        index = 2
        while index + 9 < len(data):
            if data[index] != 0xFF:
                index += 1
                continue
            marker = data[index + 1]
            if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB):
                height = int.from_bytes(data[index + 5 : index + 7], "big")
                width = int.from_bytes(data[index + 7 : index + 9], "big")
                return width, height
            if marker in (0xD8, 0xD9) or 0xD0 <= marker <= 0xD7:
                index += 2
                continue
            length = int.from_bytes(data[index + 2 : index + 4], "big")
            if length <= 0:
                break
            index += 2 + length
    return 0, 0


def _as_box(raw: Any, size: tuple[int, int]) -> Box | None:
    if not isinstance(raw, dict):
        return None
    try:
        x = float(raw["x"])
        y = float(raw["y"])
        w = float(raw["w"])
        h = float(raw["h"])
    except (KeyError, TypeError, ValueError):
        return None
    angle = float(raw.get("angle") or 0.0)
    # Models mix normalised and pixel boxes; a coordinate above 1 must be pixels.
    width, height = size
    if max(abs(x), abs(y), w, h) > 1.0 and width > 0 and height > 0:
        x, w = x / width, w / width
        y, h = y / height, h / height
    box = Box(x=x, y=y, w=w, h=h, angle=angle).clamped()
    if box.w <= 0 or box.h <= 0:
        return None
    return box


def parse_regions(content: str, size: tuple[int, int] = (0, 0)) -> tuple[EngineRegion, ...]:
    """Turn a model reply into regions, keeping only entries that carry text and geometry."""
    match = _JSON_OBJECT.search(content or "")
    if not match:
        return ()
    try:
        payload = json.loads(match.group(0))
    except json.JSONDecodeError:
        return ()
    entries = payload.get("regions") if isinstance(payload, dict) else payload
    if not isinstance(entries, list):
        return ()

    regions: list[EngineRegion] = []
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        translation = str(entry.get("t") or "").strip()
        box = _as_box(entry.get("box"), size)
        if not translation or box is None:
            continue
        direction = VERTICAL if str(entry.get("dir") or "").lower().startswith("v") else HORIZONTAL
        raw_colour = entry.get("bg")
        colour = raw_colour if isinstance(raw_colour, str) and raw_colour.startswith("#") else None
        regions.append(
            EngineRegion(
                source=str(entry.get("s") or "").strip(),
                translation=translation,
                box=box,
                writing_direction=direction,
                background_color=colour,
            )
        )
    return tuple(regions)


class VisionOcr:
    """Vision-model adapter: one chat completion per crop, strict JSON back."""

    name = "vision"

    def __init__(
        self, settings: Settings | None = None, client: httpx.AsyncClient | None = None
    ) -> None:
        self._settings = settings
        self._client = client

    @property
    def enabled(self) -> bool:
        settings = self._settings or get_settings()
        return bool(settings.llm_api_key)

    def build_messages(self, image_bytes: bytes) -> list[dict[str, Any]]:
        settings = self._settings or get_settings()
        language = settings.target_language
        encoded = base64.b64encode(image_bytes).decode("ascii")
        return [
            {"role": "system", "content": REGION_PROMPT},
            {
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        "text": (
                            f"Dịch sang {language}. Trả về JSON đúng định dạng, "
                            "mỗi khung thoại một phần tử."
                        ),
                    },
                    {
                        "type": "image_url",
                        "image_url": {"url": f"data:image/png;base64,{encoded}"},
                    },
                ],
            },
        ]

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        settings = self._settings or get_settings()
        if not image_bytes:
            raise EngineError("vision: empty image")
        if not settings.llm_api_key:
            raise EngineError("vision: no LLM credentials (PANELLINGO_LLM_API_KEY)")
        size = image_size(image_bytes)
        payload = {
            "model": settings.vision_model or settings.llm_model,
            "messages": self.build_messages(image_bytes),
            "temperature": 0.1,
        }
        own_client = self._client is None
        client = self._client or httpx.AsyncClient(timeout=settings.llm_timeout)
        try:
            response = await client.post(
                f"{settings.llm_base_url.rstrip('/')}/chat/completions",
                headers={"Authorization": f"Bearer {settings.llm_api_key}"},
                json=payload,
            )
        except httpx.HTTPError as exc:
            raise EngineError(f"vision request failed: {exc}") from exc
        finally:
            if own_client:
                await client.aclose()
        if response.status_code != 200:
            raise EngineError(f"vision: HTTP {response.status_code}")
        try:
            content = response.json()["choices"][0]["message"]["content"]
        except (KeyError, IndexError, TypeError, ValueError) as exc:
            raise EngineError("vision: malformed completion") from exc
        regions = parse_regions(content, size)
        if not regions:
            raise EngineError("vision: no regions in the reply")
        return EngineOutput(
            regions=tuple(expand_regions(image_bytes, list(regions))),
            image_size=size,
        )
