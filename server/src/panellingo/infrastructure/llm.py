import httpx

from panellingo.core.config import get_settings

SYSTEM_PROMPT = (
    "Bạn là biên tập viên dịch truyện tranh. Chỉnh sửa bản dịch máy thành bản dịch "
    "tự nhiên, đúng ngữ cảnh truyện. Giữ nguyên tên riêng có trong bảng thuật ngữ. "
    "Chỉ trả về bản dịch đã chỉnh sửa, không thêm giải thích."
)


class PostEditor:
    def refine_prompt(self, source: str, translation: str, glossary: list[dict]) -> list[dict]:
        terms = "\n".join(f"- {t['source_term']} -> {t['target_term']}" for t in glossary)
        return [
            {"role": "system", "content": SYSTEM_PROMPT},
            {
                "role": "user",
                "content": f"Bảng thuật ngữ:\n{terms}\n\nVăn bản gốc: {source}\nBản dịch máy: {translation}",
            },
        ]

    async def refine(self, source: str, translation: str, glossary: list[dict] | None = None) -> str | None:
        settings = get_settings()
        if not settings.llm_api_key:
            return None
        messages = self.refine_prompt(source, translation, glossary or [])
        async with httpx.AsyncClient(timeout=30) as client:
            response = await client.post(
                f"{settings.llm_base_url}/chat/completions",
                headers={"Authorization": f"Bearer {settings.llm_api_key}"},
                json={"model": settings.llm_model, "messages": messages},
            )
        if response.status_code != 200:
            return None
        return response.json()["choices"][0]["message"]["content"]
