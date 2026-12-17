from __future__ import annotations

from panellingo.core.config import get_settings
from panellingo.infrastructure.llm import PostEditor
from panellingo.infrastructure.ocr.banded import BandedEngine
from panellingo.infrastructure.ocr.lens import LensOCR
from panellingo.infrastructure.ocr.vision import VisionOcr
from panellingo.modules.translation.domain.protocols import OcrEngine
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService

_store: TranslationStore | None = None
_service: TranslationService | None = None
_post_editor: PostEditor | None = None


def get_store() -> TranslationStore:
    global _store
    if _store is None:
        _store = TranslationStore(get_settings().db_path)
    return _store


def get_post_editor() -> PostEditor:
    global _post_editor
    if _post_editor is None:
        _post_editor = PostEditor()
    return _post_editor


def build_engine(name: str | None = None) -> OcrEngine:
    """Pick the OCR adapter by name; both satisfy the OcrEngine protocol.

    Every adapter is wrapped in the banding engine: an input taller than the
    endpoint's budget is cut at quiet rows so the endpoint never downscales
    the dialogue into illegibility.
    """
    choice = (name or get_settings().ocr_engine or "lens").strip().lower()
    if choice == "vision":
        return BandedEngine(VisionOcr())
    if choice == "lens":
        return BandedEngine(LensOCR())
    raise ValueError(f"unknown OCR engine: {choice} (expected 'lens' or 'vision')")


def get_translation_service() -> TranslationService:
    global _service
    if _service is None:
        _service = TranslationService(build_engine(), get_store(), get_post_editor())
    return _service


def reset() -> None:
    """Drop cached singletons (tests, or after a config change)."""
    global _store, _service, _post_editor
    if _store is not None:
        _store.close()
    _store = None
    _service = None
    _post_editor = None
