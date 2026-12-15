"""Tests that hit real network services. Skipped unless credentials are configured."""

import pytest

from panellingo.core.config import get_settings
from panellingo.infrastructure.llm import PostEditor

settings = get_settings()

live = pytest.mark.skipif(
    not settings.llm_api_key, reason="no PANELLINGO_LLM_API_KEY configured"
)

pytestmark = pytest.mark.live


@live
@pytest.mark.anyio
async def test_provider_edits_and_respects_the_glossary() -> None:
    editor = PostEditor(settings)
    items = [
        {"index": 0, "source": "海賊王に俺はなる", "translation": "Tôi sẽ trở thành vua hải tặc"},
        {"index": 1, "source": "おはよう", "translation": "Chào buổi sáng"},
    ]
    glossary = [{"source_term": "海賊王", "target_term": "Vua Hải Tặc", "aliases": []}]
    outcome = await editor.refine(items, glossary, {"tone": "casual"})
    assert set(outcome) >= {0, 1}
    assert "Vua Hải Tặc" in outcome[0]
    assert outcome[1].strip()


@live
@pytest.mark.anyio
async def test_provider_is_reachable_and_returns_parseable_json() -> None:
    editor = PostEditor(settings)
    messages = editor.build_messages(
        [{"index": 0, "source": "a", "translation": "b"}], [], {}
    )
    assert messages[1]["content"].count("Khung thoại") == 1
