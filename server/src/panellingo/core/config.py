from __future__ import annotations

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime configuration, all overridable through the environment."""

    model_config = SettingsConfigDict(
        env_prefix="PANELLINGO_",
        env_file=(".env", "../.env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Translation
    target_language: str = "vi"
    ocr_language: str = ""  # empty = let the engine auto-detect
    region_padding: float = 1.0  # >1 grows each OCR box before rendering
    ocr_engine: str = "lens"  # lens | vision (see infrastructure/ocr/)

    # Storage
    db_path: str = "panellingo.db"

    # LLM post-edit (OpenAI-compatible chat completions)
    llm_api_key: str = ""
    llm_base_url: str = "https://api.openai.com/v1"
    llm_model: str = "gpt-4o-mini"
    llm_timeout: float = 45.0
    llm_batch_size: int = 12  # max items per post-edit request; larger batches are split
    post_edit_enabled: bool = True
    vision_model: str = ""  # vision OCR model; empty = reuse llm_model

    # HTTP
    cors_origins: str = "*"


@lru_cache
def get_settings() -> Settings:
    return Settings()
