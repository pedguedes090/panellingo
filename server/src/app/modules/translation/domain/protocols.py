from typing import Protocol


class OcrEngine(Protocol):
    name: str

    async def translate(self, image_bytes: bytes) -> tuple[str, str]: ...
