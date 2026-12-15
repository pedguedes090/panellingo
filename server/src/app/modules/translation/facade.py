from app.infrastructure.llm import PostEditor
from app.infrastructure.ocr.lens import LensOCR
from app.modules.translation.repository.store import TranslationStore
from app.modules.translation.service.translation_service import TranslationService

_store = None
_service = None


def get_translation_service() -> TranslationService:
    global _service
    if _service is None:
        _service = TranslationService(LensOCR(), get_store(), PostEditor())
    return _service


def get_store() -> TranslationStore:
    global _store
    if _store is None:
        from app.core.config import get_settings

        _store = TranslationStore(get_settings().db_path)
    return _store


def get_post_editor() -> PostEditor:
    return PostEditor()
