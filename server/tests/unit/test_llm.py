import json

import httpx
import pytest

from panellingo.core.config import Settings
from panellingo.infrastructure.llm import PostEditor


def test_parse_plain_json() -> None:
    payload = '[{"i": 0, "t": "Xin chào"}, {"i": 2, "t": "Tạm biệt"}]'
    assert PostEditor.parse(payload) == {0: "Xin chào", 2: "Tạm biệt"}


def test_parse_json_inside_prose_or_fence() -> None:
    payload = 'Đây là kết quả:\n```json\n[{"i": 1, "t": "Ok"}]\n```\nHết.'
    assert PostEditor.parse(payload) == {1: "Ok"}


def test_parse_tolerates_junk() -> None:
    assert PostEditor.parse("không có gì") == {}
    assert PostEditor.parse('[{"i": "x", "t": "y"}]') == {}
    assert PostEditor.parse('[{"i": 0, "t": "   "}]') == {}
    assert PostEditor.parse('{"i": 0, "t": "no array"}') == {}
    assert PostEditor.parse("") == {}


def test_build_messages_injects_glossary_and_style() -> None:
    editor = PostEditor(Settings(llm_api_key="k"))
    messages = editor.build_messages(
        [{"index": 0, "source": "ルフィ", "translation": "Luffy"}],
        [{"source_term": "ルフィ", "target_term": "Luffy", "aliases": ["Monkey D. Luffy"]}],
        {"tone": "casual"},
    )
    assert messages[0]["role"] == "system"
    user = messages[1]["content"]
    assert "ルフィ -> Luffy" in user
    assert "Monkey D. Luffy" in user
    assert "tone: casual" in user
    assert '"s": "ルフィ"' in user


def test_build_messages_only_includes_terms_present_in_the_batch() -> None:
    editor = PostEditor(Settings(llm_api_key="k"))
    glossary = [
        {"source_term": "ルフィ", "target_term": "Luffy"},
        {"source_term": "ゾロ", "target_term": "Zoro"},
    ]
    messages = editor.build_messages(
        [{"index": 0, "source": "ゾロが来た", "translation": "Zoro đến"}],
        glossary,
        {},
    )
    user = messages[1]["content"]
    assert "ゾロ -> Zoro" in user
    assert "ルフィ -> Luffy" not in user


def test_disabled_without_key_returns_empty() -> None:
    editor = PostEditor(Settings(llm_api_key=""))
    assert editor.enabled is False


def test_disabled_when_post_edit_switched_off() -> None:
    editor = PostEditor(Settings(llm_api_key="k", post_edit_enabled=False))
    assert editor.enabled is False


@pytest.mark.anyio
async def test_refine_is_a_noop_without_credentials() -> None:
    editor = PostEditor(Settings(llm_api_key=""))
    outcome = await editor.refine([{"index": 0, "source": "a", "translation": "b"}], [], {})
    assert outcome == {}


@pytest.mark.anyio
async def test_refine_survives_unreachable_provider() -> None:
    editor = PostEditor(
        Settings(llm_api_key="k", llm_base_url="http://127.0.0.1:9/v1", llm_timeout=1.0)
    )
    outcome = await editor.refine([{"index": 0, "source": "a", "translation": "b"}], [], {})
    assert outcome == {}


@pytest.mark.anyio
async def test_refine_drops_indexes_outside_the_batch(monkeypatch) -> None:
    content = '[{"i": 1, "t": "Ok"}, {"i": 7, "t": "Trôi"}, {"i": -1, "t": "Âm"}]'
    transport = httpx.MockTransport(
        lambda request: httpx.Response(200, json={"choices": [{"message": {"content": content}}]})
    )
    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "panellingo.infrastructure.llm.httpx.AsyncClient",
        lambda *args, **kwargs: real_client(transport=transport),
    )
    editor = PostEditor(Settings(llm_api_key="k"))
    outcome = await editor.refine(
        [
            {"index": 0, "source": "a", "translation": "b"},
            {"index": 1, "source": "c", "translation": "d"},
        ],
        [],
        {},
    )
    assert outcome == {1: "Ok"}


def _echo_transport(seen: list[list[int]], fail_on: set[int] = frozenset()):
    """A provider that echoes every batched item back as {i, t: T<i>}."""

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        items = json.loads(body["messages"][1]["content"].splitlines()[-1])
        seen.append([item["i"] for item in items])
        if seen and len(seen) in fail_on:
            return httpx.Response(500)
        reply = json.dumps(
            [{"i": item["i"], "t": f"T{item['i']}"} for item in items],
            ensure_ascii=False,
        )
        return httpx.Response(200, json={"choices": [{"message": {"content": reply}}]})

    return httpx.MockTransport(handler)


def _mocked(monkeypatch, transport: httpx.MockTransport) -> None:
    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "panellingo.infrastructure.llm.httpx.AsyncClient",
        lambda *args, **kwargs: real_client(transport=transport),
    )


@pytest.mark.anyio
async def test_refine_splits_large_batches_and_merges(monkeypatch) -> None:
    seen: list[list[int]] = []
    _mocked(monkeypatch, _echo_transport(seen))
    editor = PostEditor(Settings(llm_api_key="k", llm_batch_size=12))
    items = [{"index": i, "source": f"s{i}", "translation": f"m{i}"} for i in range(25)]
    outcome = await editor.refine(items, [], {})
    assert [len(chunk) for chunk in seen] == [12, 12, 1]
    assert outcome == {i: f"T{i}" for i in range(25)}


@pytest.mark.anyio
async def test_refine_keeps_chunks_around_a_failed_one(monkeypatch) -> None:
    seen: list[list[int]] = []
    _mocked(monkeypatch, _echo_transport(seen, fail_on={2}))
    editor = PostEditor(Settings(llm_api_key="k", llm_batch_size=2))
    items = [{"index": i, "source": f"s{i}", "translation": f"m{i}"} for i in range(6)]
    outcome = await editor.refine(items, [], {})
    assert [len(chunk) for chunk in seen] == [2, 2, 2]  # every chunk was still sent
    assert outcome == {0: "T0", 1: "T1", 4: "T4", 5: "T5"}  # the 500 only ate its own chunk
