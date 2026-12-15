from __future__ import annotations

from typing import Protocol, runtime_checkable

from panellingo.modules.translation.domain.entities import EngineOutput


@runtime_checkable
class OcrEngine(Protocol):
    """Image in, text regions out. Implemented by every OCR/translate adapter."""

    name: str

    async def translate(self, image_bytes: bytes) -> EngineOutput: ...


@runtime_checkable
class PostEditor(Protocol):
    """Rewrites machine translations with the series glossary injected."""

    async def refine(
        self,
        items: list[dict[str, str | int]],
        glossary: list[dict],
        settings: dict[str, str],
    ) -> dict[int, str]: ...
