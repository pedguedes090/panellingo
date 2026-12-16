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
