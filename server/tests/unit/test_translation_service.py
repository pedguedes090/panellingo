import asyncio
import json

import httpx
import pytest

from panellingo.core.config import Settings
from panellingo.infrastructure.llm import PostEditor
from panellingo.modules.translation.domain.entities import Box, EngineOutput, EngineRegion
from panellingo.modules.translation.repository.store import TranslationStore
from panellingo.modules.translation.service.translation_service import TranslationService


class StubEngine:
    name = "stub"

    def __init__(self, regions: list[EngineRegion] | None = None) -> None:
        self.calls = 0
        self._regions = regions or [
            EngineRegion(
                source="おはよう", translation="Chào buổi sáng", box=Box(0.1, 0.1, 0.2, 0.1)
            ),
            EngineRegion(source="海賊", translation="Hải tặc", box=Box(0.5, 0.5, 0.2, 0.1)),
        ]

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        self.calls += 1
        return EngineOutput(regions=tuple(self._regions), image_size=(400, 120))


class YieldingEngine(StubEngine):
    """StubEngine that yields to the loop, so concurrent translates really interleave."""

    async def translate(self, image_bytes: bytes) -> EngineOutput:
        self.calls += 1
        await asyncio.sleep(0)
        return EngineOutput(regions=tuple(self._regions), image_size=(400, 120))


class StubEditor:
    enabled = True

    def __init__(self, mapping: dict[int, str] | None = None) -> None:
        self.seen: list[dict] = []
        self.glossary: list[dict] = []
        self.settings: dict[str, str] = {}
        self._mapping = mapping

    async def refine(self, items, glossary, settings):
        self.seen = list(items)
        self.glossary = glossary
        self.settings = settings
        if self._mapping is not None:
            return self._mapping
        return {item["index"]: f"{item['translation']} (edited)" for item in items}


def test_build_engine_picks_by_name() -> None:
    from panellingo.modules.translation.facade import build_engine

    assert build_engine("lens").name == "lens"
    assert build_engine("vision").name == "vision"
    with pytest.raises(ValueError):
        build_engine("nope")


def _service(
    tmp_path, editor=None, regions=None
) -> tuple[TranslationService, StubEngine, TranslationStore]:
    store = TranslationStore(str(tmp_path / "svc.db"))
    engine = StubEngine(regions)
    service = TranslationService(
        engine, store, editor, settings=Settings(db_path=str(tmp_path / "svc.db"))
    )
    return service, engine, store


@pytest.mark.anyio
async def test_translate_returns_region_geometry(tmp_path) -> None:
    service, _, store = _service(tmp_path)
    result = await service.translate(b"png", series_id="op", chapter=2, page=5)
    assert result.cached is False
    assert len(result.regions) == 2
    assert result.regions[0].box.as_dict()["w"] == 0.2
    assert result.regions[0].id is not None
    assert result.image_size == (400, 120)
    assert store.stats()["segments"] == 2
    assert (
        store.image_segments(result.regions[0].id and store.list_segments()[0]["image_hash"]) != []
    )


@pytest.mark.anyio
async def test_second_call_hits_image_cache_and_skips_engine(tmp_path) -> None:
    service, engine, store = _service(tmp_path)
    first = await service.translate(b"png")
    second = await service.translate(b"png")
    assert engine.calls == 1
    assert second.cached is True
    assert len(second.regions) == 2
    assert second.regions[0].cached is True
    assert first.regions[0].translation == second.regions[0].translation
    assert store.metrics()["image_hit"] == 1


@pytest.mark.anyio
async def test_metrics_are_flushed_once_per_translate(tmp_path) -> None:
    service, _, store = _service(tmp_path)
    flushes: list[dict[str, int]] = []
    direct: list[str] = []
    store.bump_many = lambda counts: flushes.append(dict(counts))
    store.bump = lambda key, amount=1: direct.append(key)
    await service.translate(b"png")
    await service.translate(b"png")  # second call goes through the image cache
    assert direct == []  # no per-counter commits during the request
    assert len(flushes) == 2  # one batched write per translate call
    assert flushes[0] == {"translate_total": 1, "region_miss": 2}
    assert flushes[1] == {"translate_total": 1, "image_hit": 1}


@pytest.mark.anyio
async def test_refresh_reruns_engine_and_post_edit_without_touching_confirmed(tmp_path) -> None:
    editor = StubEditor()
    service, engine, store = _service(tmp_path, editor)
    await service.translate(b"png")
    second = await service.translate(b"png", refresh=True)
    assert engine.calls == 2  # the image cache did not answer
    assert store.metrics().get("image_hit", 0) == 0
    assert second.cached is False
    assert all(region.cached is False for region in second.regions)
    image_hash = store.list_segments()[0]["image_hash"]
    rows = {segment["source_raw"]: segment for segment in store.image_segments(image_hash)}
    assert rows["おはよう"]["translation"] == "Chào buổi sáng (edited)"  # post-edit ran again
    assert rows["おはよう"]["version"] == 2  # bumped, so other clients get a 409
    assert len(rows) == 2  # refreshed in place, no duplicates


@pytest.mark.anyio
async def test_concurrent_same_image_translates_do_not_duplicate_segments(tmp_path) -> None:
    store = TranslationStore(str(tmp_path / "svc.db"))
    engine = YieldingEngine()
    service = TranslationService(engine, store, settings=Settings(db_path=str(tmp_path / "svc.db")))
    first, second = await asyncio.gather(service.translate(b"png"), service.translate(b"png"))
    assert engine.calls == 2  # both miss the image cache; the store absorbs the race
    assert len(first.regions) == 2 and len(second.regions) == 2
    assert store.stats()["segments"] == 2


@pytest.mark.anyio
async def test_new_image_reuses_translation_per_region(tmp_path) -> None:
    service, _, store = _service(tmp_path)
    await service.translate(b"first-image")
    result = await service.translate(b"second-image")
    assert result.cached is False
    assert all(region.cached for region in result.regions)
    assert store.metrics()["region_hit"] == 2


@pytest.mark.anyio
async def test_post_editor_only_sees_cache_misses(tmp_path) -> None:
    editor = StubEditor()
    store = TranslationStore(str(tmp_path / "svc.db"))
    store.save_translation(
        "cache-only", "default", "stub", [{"source": "おはよう", "translation": "Chào", "box": {}}]
    )
    service = TranslationService(
        StubEngine(), store, editor, settings=Settings(db_path=str(tmp_path / "svc.db"))
    )
    await service.translate(b"png")
    assert [item["source"] for item in editor.seen] == ["海賊"]


@pytest.mark.anyio
async def test_refined_translation_is_stored(tmp_path) -> None:
    editor = StubEditor({0: "Bản dịch đã biên tập"})
    service, _, store = _service(tmp_path, editor)
    await service.translate(b"png")
    segments = store.list_segments()
    assert segments[0]["translation"] == "Bản dịch đã biên tập"
    assert segments[0]["status"] == "refined"
    assert segments[1]["status"] == "draft"


@pytest.mark.anyio
async def test_glossary_and_settings_reach_the_editor(tmp_path) -> None:
    editor = StubEditor()
    service, _, store = _service(tmp_path, editor)
    store.save_term("op", "おはよう", "Chào nhé", "phrase", "", aliases=["Ohayou"])
    store.set_settings({"tone": "casual"}, series_id="op")
    await service.translate(b"png", series_id="op")
    assert editor.glossary[0]["target_term"] == "Chào nhé"
    assert editor.settings["tone"] == "casual"
    assert store.stats()["glossary_hits"] == 1


@pytest.mark.anyio
async def test_post_editor_only_gets_glossary_terms_in_the_batch(tmp_path, monkeypatch) -> None:
    captured: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        captured.append(body["messages"][1]["content"])
        return httpx.Response(200, json={"choices": [{"message": {"content": "[]"}}]})

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "panellingo.infrastructure.llm.httpx.AsyncClient",
        lambda *args, **kwargs: real_client(transport=httpx.MockTransport(handler)),
    )
    store = TranslationStore(str(tmp_path / "svc.db"))
    editor = PostEditor(Settings(llm_api_key="k"))
    service = TranslationService(
        StubEngine(), store, editor, settings=Settings(db_path=str(tmp_path / "svc.db"))
    )
    store.save_term("default", "おはよう", "Chào nhé")
    store.save_term("default", "ゾロ", "Zoro")
    await service.translate(b"png")
    user = captured[0]
    assert "おはよう -> Chào nhé" in user  # in the batch, so it is injected
    assert "ゾロ -> Zoro" not in user  # not in the batch, so the prompt stays small


@pytest.mark.anyio
async def test_glossary_hits_need_a_real_word_match(tmp_path) -> None:
    editor = StubEditor()
    regions = [
        EngineRegion(source="I said hi", translation="Tôi chào", box=Box(0.1, 0.1, 0.2, 0.1))
    ]
    service, _, store = _service(tmp_path, editor, regions)
    store.save_term("", "AI", "trí tuệ nhân tạo")
    await service.translate(b"png")
    # "said" contains "ai" as a substring; the word-boundary check must not count it
    assert store.stats()["glossary_hits"] == 0


@pytest.mark.anyio
async def test_padding_grows_boxes(tmp_path) -> None:
    service, _, store = _service(tmp_path)
    await service.translate(b"png", pad=1.4)
    box = store.list_segments()[0]["box"]
    assert box["w"] > 0.2


@pytest.mark.anyio
async def test_refine_series_updates_drafts_only(tmp_path) -> None:
    editor = StubEditor()
    service, _, store = _service(tmp_path, editor)
    await service.translate(b"png")
    segments = store.list_segments()
    store.update_translation(segments[0]["id"], "sửa tay", segments[0]["version"])
    outcome = await service.refine_series("default")
    assert outcome["candidates"] == 1
    assert [item["source"] for item in editor.seen] == ["海賊"]


@pytest.mark.anyio
async def test_refine_series_without_editor_raises(tmp_path) -> None:
    from panellingo.core.exceptions import NotFoundError

    service, _, _ = _service(tmp_path, editor=None)
    with pytest.raises(NotFoundError):
        await service.refine_series("default")


def test_short_text_over_a_large_area_is_dropped_as_art() -> None:
    from panellingo.modules.translation.service.translation_service import (
        _drop_art_misdetections,
    )

    ghost_face = EngineRegion(
        source="عال", translation="cao", box=Box(x=0.84, y=0.14, w=0.16, h=0.13)
    )
    book_spine = EngineRegion(
        source="师帖", translation="Thư mời", box=Box(x=0.48, y=0.11, w=0.12, h=0.63)
    )
    sentence = EngineRegion(
        source="我哪会教徒弟啊况且天庭强者众多",
        translation="x",
        box=Box(x=0.19, y=0.30, w=0.47, h=0.19),
    )
    watermark = EngineRegion(
        source="包子漫畫", translation="x", box=Box(x=0.47, y=0.03, w=0.12, h=0.03)
    )
    kept = _drop_art_misdetections((ghost_face, book_spine, sentence, watermark), (970, 919))
    assert [region.source for region in kept] == [sentence.source, watermark.source]
