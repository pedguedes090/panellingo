from functools import lru_cache

from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    target_language: str = "vi"
    db_path: str = "panellingo.db"
    llm_api_key: str = ""
    llm_base_url: str = "https://api.openai.com/v1"
    llm_model: str = "gpt-4o-mini"


@lru_cache
def get_settings() -> Settings:
    return Settings()
