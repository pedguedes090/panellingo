import pytest

from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService


class StubEngine:
    name = "stub"

    async def translate(self, image_bytes: bytes) -> tuple[str, str]:
        return "おはよう", "Chào buổi sáng"


@pytest.mark.anyio
async def test_translate_and_cache(tmp_path) -> None:
    store = TranslationStore(str(tmp_path / "test.db"))
    service = TranslationService(StubEngine(), store)
    first = await service.translate(b"png-bytes")
    assert first.cached is False
    assert first.translation == "Chào buổi sáng"
    second = await service.translate(b"png-bytes")
    assert second.cached is True
    assert second.translation == "Chào buổi sáng"


@pytest.mark.anyio
async def test_glossary_passed_to_post_editor(tmp_path) -> None:
    store = TranslationStore(str(tmp_path / "test.db"))
    store.save_term("onepiece", "Luffy", "Lùfy", "character", "")
    seen = {}

    class Editor:
        async def refine(self, source: str, translation: str, glossary: list[dict]) -> str | None:
            seen["glossary"] = glossary
            return "bản dịch đã chỉnh"

    service = TranslationService(StubEngine(), store, Editor())
    result = await service.translate(b"png-bytes", series_id="onepiece")
    assert result.cached is False
    assert result.translation == "bản dịch đã chỉnh"
    assert seen["glossary"][0]["target_term"] == "Lùfy"


@pytest.mark.anyio
async def test_store_term_and_list(tmp_path) -> None:
    store = TranslationStore(str(tmp_path / "test.db"))
    store.save_term("onepiece", "Luffy", "Lùfy", "character", "")
    store.save_term("", "Zoro", "Zoro", "character", "")
    terms = store.list_terms("onepiece")
    assert len(terms) == 2
