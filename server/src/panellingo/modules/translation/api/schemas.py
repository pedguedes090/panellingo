from __future__ import annotations

import base64
import binascii
from typing import Any

from pydantic import BaseModel, Field, field_validator


def decode_base64_image(value: str) -> bytes:
    raw = value.split(",", 1)[1] if value.startswith("data:") and "," in value else value
    try:
        return base64.b64decode(raw, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("image must be valid base64 image bytes") from exc


class BoxModel(BaseModel):
    x: float
    y: float
    w: float
    h: float
    angle: float = 0.0


class RegionModel(BaseModel):
    id: int | None = None
    source: str = ""
    translation: str = ""
    box: BoxModel
    writing_direction: str = "horizontal"
    alignment: str = "left"
    text_color: str | None = None
    background_color: str | None = None
    status: str = "draft"
    version: int = 1
    cached: bool = False
    refined: bool = False


class TranslateRequest(BaseModel):
    image: str
    series_id: str = "default"
    chapter: int | None = None
    page: int | None = None
    pad: float | None = Field(default=None, ge=1.0, le=3.0)
    refresh: bool = False  # skip both caches; never overwrites a confirmed row

    @field_validator("image")
    @classmethod
    def check_image(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("image must not be empty")
        decode_base64_image(value)
        return value

    def image_bytes(self) -> bytes:
        return decode_base64_image(self.image)


class TranslateResponse(BaseModel):
    source: str
    translation: str
    engine: str
    cached: bool
    image_width: int = 0
    image_height: int = 0
    detected_language: str = ""
    regions: list[RegionModel] = []
    # The composited overlay picture (base64 PNG): every block's text area
    # erased the way Chromium's renderer does, with the refined text fitted
    # in. Clients stamp it over the page; None means "render the boxes".
    overlay_image: str | None = None
    timings_ms: dict[str, float] = {}


class SegmentUpdateRequest(BaseModel):
    translation: str
    version: int
    edited_by: str = ""


class SegmentResponse(BaseModel):
    id: int
    image_hash: str = ""
    series_id: str = "default"
    chapter: int | None = None
    page: int | None = None
    ord: int = 0
    box: BoxModel
    source: str = ""
    translation: str = ""
    engine: str = ""
    writing_direction: str = "horizontal"
    alignment: str = "left"
    status: str = "draft"
    version: int = 1
    updated_at: str = ""


class TermRequest(BaseModel):
    source_term: str
    target_term: str
    series_id: str = ""
    pos: str = ""
    notes: str = ""
    aliases: list[str] = []


class SeriesRequest(BaseModel):
    id: str
    title: str = ""
    site: str = ""


class SettingsRequest(BaseModel):
    values: dict[str, str]
    user_id: str = ""
    series_id: str = ""


class RefineRequest(BaseModel):
    series_id: str
    chapter: int | None = None
    force: bool = False


class AckResponse(BaseModel):
    ok: bool = True
    detail: dict[str, Any] | None = None
