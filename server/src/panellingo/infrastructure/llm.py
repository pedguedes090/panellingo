from __future__ import annotations

import json
import re
from typing import Any

import httpx

from panellingo.core.config import Settings, get_settings
from panellingo.modules.translation.domain.glossary import relevant_terms

SYSTEM_PROMPT = (
    "Bạn là biên tập viên dịch truyện tranh (manga/manhwa/manhua) sang tiếng Việt. "
    "Bạn nhận danh sách các khung thoại kèm bản dịch máy và trả về bản dịch đã biên tập.\n"
    "Quy tắc:\n"
    "- Giữ đúng thuật ngữ trong bảng thuật ngữ, kể cả tên riêng và cách xưng hô.\n"
    "- Câu ngắn, tự nhiên, đúng khẩu khí nhân vật; không thêm lời dẫn, không giải thích.\n"
    "- Trường t CHỈ chứa lời dịch cuối cùng. Cấm ghi chú, cấm giải thích, cấm nêu "
    "phương án thay thế, cấm mũi tên ->, cấm chữ 'Sửa:'. Nếu bản dịch máy đã ổn, "
    "trả lại nó (có chỉnh nhỏ).\n"
    "- Giữ nguyên số khung (i) và thứ tự; chỉ trả về JSON.\n"
    'Định dạng trả về: [{"i": 0, "t": "bản dịch"}, {"i": 1, "t": "..."}]'
)

_JSON_BLOCK = re.compile(r"\[.*\]", re.DOTALL)


class PostEditor:
    """LLM post-edit for machine translations, glossary and tone aware."""

    def __init__(self, settings: Settings | None = None) -> None:
        self._settings = settings

    @property
    def enabled(self) -> bool:
        settings = self._settings or get_settings()
        return bool(settings.llm_api_key) and settings.post_edit_enabled

    def build_messages(
        self,
        items: list[dict[str, Any]],
        glossary: list[dict[str, Any]],
        settings: dict[str, str] | None = None,
    ) -> list[dict[str, str]]:
        # Only the terms this batch actually uses go into the prompt: a series
        # glossary can be hundreds of lines, and unused terms bloat the request
        # and invite the model to force them in.
        sources = [str(item.get("source") or "") for item in items]
        terms = "\n".join(
            f"- {term['source_term']} -> {term['target_term']}"
            + (f" (bí danh: {', '.join(term['aliases'])})" if term.get("aliases") else "")
            for term in relevant_terms(sources, glossary)
        )
        style = "\n".join(f"- {key}: {value}" for key, value in (settings or {}).items())
        payload = json.dumps(
            [{"i": item["index"], "s": item["source"], "m": item["translation"]} for item in items],
            ensure_ascii=False,
        )
        user = (
            f"Bảng thuật ngữ:\n{terms or '(trống)'}\n\n"
            f"Thiết lập phong cách:\n{style or '(mặc định)'}\n\n"
            f"Khung thoại (JSON, s = nguyên văn, m = bản dịch máy):\n{payload}"
        )
        return [{"role": "system", "content": SYSTEM_PROMPT}, {"role": "user", "content": user}]

    async def refine(
        self,
        items: list[dict[str, Any]],
        glossary: list[dict[str, Any]] | None = None,
        settings: dict[str, str] | None = None,
    ) -> dict[int, str]:
        if not items or not self.enabled:
            return {}
        config = self._settings or get_settings()
        # A dense page (30+ bubbles) does not fit one request inside llm_timeout:
        # split it, and let one failing chunk cost only itself.
        results: dict[int, str] = {}
        chunk_size = max(1, config.llm_batch_size)
        for start in range(0, len(items), chunk_size):
            chunk = items[start : start + chunk_size]
            results.update(
                await self._refine_chunk(config, chunk, len(items), glossary or [], settings or {})
            )
        return results

    async def _refine_chunk(
        self,
        config: Settings,
        items: list[dict[str, Any]],
        total: int,
        glossary: list[dict[str, Any]],
        settings: dict[str, str],
    ) -> dict[int, str]:
        messages = self.build_messages(items, glossary, settings)
        try:
            async with httpx.AsyncClient(timeout=config.llm_timeout) as client:
                response = await client.post(
                    f"{config.llm_base_url.rstrip('/')}/chat/completions",
                    headers={"Authorization": f"Bearer {config.llm_api_key}"},
                    json={
                        "model": config.llm_model,
                        "messages": messages,
                        "temperature": 0.2,
                    },
                )
        except httpx.HTTPError:
            return {}
        if response.status_code != 200:
            return {}
        try:
            content = response.json()["choices"][0]["message"]["content"]
        except (KeyError, IndexError, ValueError, TypeError):
            return {}
        # A model that renumbers hallucinates: an index outside the batch would
        # silently land on another bubble, so out-of-range answers are dropped.
        # The bound is the whole batch: chunk items keep their global indexes.
        parsed = self.parse(content)
        return {index: text for index, text in parsed.items() if 0 <= index < total}

    @staticmethod
    def parse(content: str) -> dict[int, str]:
        match = _JSON_BLOCK.search(content or "")
        if not match:
            return {}
        try:
            parsed = json.loads(match.group(0))
        except json.JSONDecodeError:
            return {}
        if not isinstance(parsed, list):
            return {}
        result: dict[int, str] = {}
        for entry in parsed:
            if not isinstance(entry, dict):
                continue
            try:
                index = int(entry["i"])
            except (KeyError, TypeError, ValueError):
                continue
            text = entry.get("t")
            if isinstance(text, str) and text.strip():
                result[index] = text.strip()
        return result
