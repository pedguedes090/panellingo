from chrome_lens_py import LensAPI, LensException

from panellingo.core.exceptions import EngineError

TARGET_LANGUAGE = "vi"


class LensOCR:
    name = "lens"

    def __init__(self) -> None:
        self._api = LensAPI()

    async def translate(self, image_bytes: bytes) -> tuple[str, str]:
        try:
            result = await self._api.process_image(
                image_bytes,
                target_translation_language=TARGET_LANGUAGE,
            )
        except LensException as exc:
            raise EngineError(str(exc)) from exc
        return result["ocr_text"], result["translated_text"]
