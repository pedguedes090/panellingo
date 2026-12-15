import base64

from pydantic import BaseModel, field_validator


class TranslateRequest(BaseModel):
    image: str
    series_id: str = "default"

    @field_validator("image")
    @classmethod
    def check_image(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("image must not be empty")
        base64.b64decode(value, validate=True)
        return value

    def image_bytes(self) -> bytes:
        return base64.b64decode(self.image, validate=True)


class TranslateResponse(BaseModel):
    source: str
    translation: str
    engine: str
    cached: bool


class TermRequest(BaseModel):
    source_term: str
    target_term: str
    series_id: str = ""
    pos: str = ""
    notes: str = ""


class SegmentUpdateRequest(BaseModel):
    translation: str
    version: int
