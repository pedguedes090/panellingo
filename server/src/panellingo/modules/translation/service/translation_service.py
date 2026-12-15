import hashlib
import unicodedata

from panellingo.modules.translation.domain.entities import TranslationResult
from panellingo.modules.translation.domain.protocols import OcrEngine
from panellingo.modules.translation.repository.store import TranslationStore


def normalize(text: str) -> str:
    return unicodedata.normalize("NFKC", text).strip().lower()


class TranslationService:
    def __init__(self, engine: OcrEngine, store: TranslationStore, post_editor=None) -> None:
        self._engine = engine
        self._store = store
        self._post_editor = post_editor

    @property
    def engine_name(self) -> str:
        return self._engine.name

    async def translate(self, image_bytes: bytes, series_id: str = "default") -> TranslationResult:
        image_hash = hashlib.sha256(image_bytes).hexdigest()
        by_hash = self._store.find_segment_by_hash(image_hash)
        if by_hash is not None:
            return TranslationResult(source=by_hash["source_raw"], translation=by_hash["translation"], cached=True)
        source, engine_translation = await self._engine.translate(image_bytes)
        source_norm = normalize(source)
        cached = self._store.find_translation(source_norm)
        if cached is not None:
            self._store.save_segment(series_id, source_norm, source, cached, self._engine.name, image_hash)
            return TranslationResult(source=source, translation=cached, cached=True)
        translation = engine_translation
        if self._post_editor is not None:
            glossary = self._store.list_terms(series_id)
            refined = await self._post_editor.refine(source, engine_translation, glossary)
            if refined:
                translation = refined
        self._store.save_segment(series_id, source_norm, source, translation, self._engine.name, image_hash)
        return TranslationResult(source=source, translation=translation, cached=False)
